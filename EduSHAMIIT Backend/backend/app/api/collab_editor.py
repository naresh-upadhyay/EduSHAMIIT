"""
EduSHAMIIT Enterprise Multi-Format Collaborative Document Suite.
Provides real-time multi-user simultaneous viewing, editing, cursor synchronization,
autosaving, and version-committed saving for:
  - Spreadsheets: Excel (.xlsx, .xls) & CSV (.csv)
  - Documents: Word (.docx, .doc), Rich Text (.rtf), Plain Text (.txt, .md)
  - Presentations: PowerPoint (.pptx, .ppt)
  - PDF & Media Documents (.pdf)
"""

from app.utils.csv_safety import SafeCsvDictWriter, SafeCsvWriter
import os
import io
import re
import csv
import json
import html as _html
import base64
import time
import uuid
import zlib
import hashlib
import asyncio
import logging
import zipfile
import mimetypes
import urllib.parse
import xml.etree.ElementTree as ET
from datetime import datetime, date, timezone
from typing import Optional, List, Dict, Any, Tuple

import httpx
from fastapi import WebSocket, WebSocketDisconnect

logger = logging.getLogger(__name__)

_COLLAB_REDIS_MAX_COMPRESSED_BYTES = 4 * 1024 * 1024
_COLLAB_REDIS_DEBOUNCE_SECONDS = 3.0
_COLLAB_IDLE_EVICT_SECONDS = 300.0


_UNSET = object()
openpyxl = _UNSET
docx = _UNSET
pptx = _UNSET


def _get_openpyxl():
    if openpyxl is not _UNSET:
        return openpyxl
    try:
        import importlib
        mod = importlib.import_module("openpyxl")
        importlib.import_module("openpyxl.utils")
        return mod
    except ImportError:
        return None


def _get_docx():
    if docx is not _UNSET:
        return docx
    try:
        import importlib
        return importlib.import_module("docx")
    except ImportError:
        return None


def _get_docx_shared():
    try:
        import docx.shared as docx_shared
        return docx_shared
    except ImportError:
        return None


def _get_pptx():
    if pptx is not _UNSET:
        return pptx
    try:
        import importlib
        mod = importlib.import_module("pptx")
        importlib.import_module("pptx.util")
        return mod
    except ImportError:
        return None


def _encode_collab_redis_state(state_dict: dict) -> Optional[str]:
    """Serialize + zlib-compress collaborative state; returns None if compressed size exceeds safety cap."""
    raw_bytes = json.dumps(state_dict, default=str).encode("utf-8")
    compressed = zlib.compress(raw_bytes, level=6)
    if len(compressed) > _COLLAB_REDIS_MAX_COMPRESSED_BYTES:
        return None
    return "ZLIB1:" + base64.b64encode(compressed).decode("ascii")


def _decode_collab_redis_state(raw_value: Any) -> Optional[dict]:
    if not raw_value:
        return None
    text = raw_value.decode("utf-8", errors="ignore") if isinstance(raw_value, (bytes, bytearray)) else str(raw_value)
    if text.startswith("ZLIB1:"):
        raw_bytes = zlib.decompress(base64.b64decode(text[6:].encode("ascii")))
        return json.loads(raw_bytes.decode("utf-8"))
    return json.loads(text)

COLLAB_COLORS = [
    "#2563EB", # Royal Blue
    "#10B981", # Emerald
    "#F59E0B", # Amber
    "#8B5CF6", # Purple
    "#EC4899", # Pink
    "#06B6D4", # Cyan
    "#F97316", # Orange
    "#14B8A6", # Teal
    "#6366F1", # Indigo
    "#84CC16", # Lime
]


def resolve_local_file_path(storage_path: Optional[str]) -> Optional[str]:
    """Find the local physical file path across docker volumes and host paths."""
    if not storage_path:
        return None
    clean_rel = str(storage_path).strip().lstrip("/\\")
    candidates = [
        storage_path,
        clean_rel,
        os.path.join(os.getcwd(), clean_rel),
        os.path.join(os.getcwd(), "volumes", clean_rel),
        os.path.join("/app", clean_rel),
        os.path.join("/app", "volumes", clean_rel),
    ]
    for p in candidates:
        if p and os.path.exists(p) and os.path.isfile(p) and os.path.getsize(p) > 0:
            return p
    return None


def _extract_supabase_object_candidates(doc_metadata: dict) -> List[str]:
    """Derive safe Supabase Storage object paths (`bucket/key`) from document metadata."""
    paths: List[str] = []
    file_url = str(doc_metadata.get("file_url") or "").strip()
    if file_url:
        try:
            parsed = urllib.parse.urlparse(file_url)
            url_path = parsed.path or file_url
            for marker in (
                "/storage/v1/object/public/",
                "/storage/v1/object/authenticated/",
                "/storage/v1/object/sign/",
                "/storage/v1/object/",
            ):
                if marker in url_path:
                    obj_path = url_path.split(marker, 1)[1].lstrip("/")
                    if obj_path and obj_path not in paths:
                        paths.append(obj_path)
                    break
        except Exception:
            pass

    doc_id = str(doc_metadata.get("id") or "").strip()
    inst_id = str(doc_metadata.get("institute_id") or "").strip()
    file_name = str(doc_metadata.get("file_name") or "").strip()
    storage_path = str(doc_metadata.get("storage_path") or "").strip()
    ext = ""
    if "." in storage_path:
        ext = storage_path.rsplit(".", 1)[-1].lower()
    elif "." in file_name:
        ext = file_name.rsplit(".", 1)[-1].lower()

    if doc_id and inst_id and ext:
        for actor_key in ("owner_id", "created_by", "uploaded_by_id"):
            uid = str(doc_metadata.get(actor_key) or "").strip()
            if uid:
                candidate = f"documents/{inst_id}/{uid}/{doc_id}.{ext}"
                if candidate not in paths:
                    paths.append(candidate)
        flat_candidate = f"documents/{inst_id}/{doc_id}.{ext}"
        if flat_candidate not in paths:
            paths.append(flat_candidate)
    return paths


async def ensure_local_document_file(doc_metadata: dict) -> Optional[str]:
    """
    Resolve document bytes on local disk, or hydrate from configured Supabase Storage
    when the container filesystem does not have the file cached locally.
    """
    storage_path = doc_metadata.get("storage_path")
    local = resolve_local_file_path(storage_path)
    if local:
        return local

    doc_id = str(doc_metadata.get("id") or "").strip()
    inst_id = str(doc_metadata.get("institute_id") or "").strip()
    file_name = str(doc_metadata.get("file_name") or "").strip()
    ft = str(doc_metadata.get("file_type") or "").strip().lower()
    ext = (
        storage_path.rsplit(".", 1)[-1].lower()
        if storage_path and "." in str(storage_path)
        else (file_name.rsplit(".", 1)[-1].lower() if "." in file_name else (ft or "bin"))
    )

    if not storage_path and doc_id and inst_id:
        storage_path = f"assets/documents/{inst_id}/{doc_id}.{ext}"

    object_paths = _extract_supabase_object_candidates(doc_metadata)
    if not object_paths:
        return None

    try:
        try:
            from app.config import settings
            cfg_url = getattr(settings, "SUPABASE_URL", "") or ""
            cfg_key = getattr(settings, "SUPABASE_SERVICE_ROLE_KEY", "") or ""
        except Exception:
            cfg_url, cfg_key = "", ""
        supabase_url = (os.environ.get("SUPABASE_URL") or cfg_url or "").rstrip("/")
        service_key = (
            os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
            or os.environ.get("SERVICE_ROLE_KEY")
            or cfg_key
            or ""
        )
        if not supabase_url or not service_key:
            return None

        headers = {
            "apikey": service_key,
            "Authorization": f"Bearer {service_key}",
        }
        async with httpx.AsyncClient(timeout=12.0) as client:
            for obj_path in object_paths:
                for endpoint_prefix in (
                    f"{supabase_url}/storage/v1/object/authenticated",
                    f"{supabase_url}/storage/v1/object",
                ):
                    try:
                        resp = await client.get(f"{endpoint_prefix}/{obj_path}", headers=headers)
                        if resp.status_code == 200 and resp.content:
                            rel_target = str(storage_path).strip().lstrip("/\\")
                            target_path = (
                                rel_target
                                if os.path.isabs(str(storage_path or ""))
                                else os.path.join(os.getcwd(), rel_target)
                            )
                            os.makedirs(os.path.dirname(target_path), exist_ok=True)
                            tmp_path = f"{target_path}.{uuid.uuid4().hex[:8]}.tmp"
                            with open(tmp_path, "wb") as f:
                                f.write(resp.content)
                            os.replace(tmp_path, target_path)
                            return target_path
                    except Exception:
                        continue
    except Exception as e:
        logger.warning(f"Supabase storage hydration failed for doc {doc_id}: {e}")
    return None


# ============================================================================
# MULTI-FORMAT PARSERS
# ============================================================================

_BINARY_SIGNATURES = (
    b"PK\x03\x04",
    b"PK\x05\x06",
    b"\xd0\xcf\x11\xe0",
    b"%PDF-",
    b"\x89PNG\r\n\x1a\n",
    b"\xff\xd8\xff",
    b"GIF87a",
    b"GIF89a",
)


def _is_binary_bytes(raw: bytes) -> bool:
    """Return True if raw file bytes appear binary rather than UTF-8/plain text."""
    if not raw:
        return False
    for sig in _BINARY_SIGNATURES:
        if raw.startswith(sig):
            return True
    sample = raw[:4096]
    if b"\x00" in sample:
        return True
    ctrl_count = sum(1 for b in sample if b < 32 and b not in (9, 10, 13))
    return (ctrl_count / max(len(sample), 1)) > 0.12


def _extract_ole_readable_text(raw_bytes: bytes) -> List[str]:
    """Safely extract readable text chunks from legacy binary .doc files without garbage."""
    chunks: List[str] = []
    # Extract UTF-16LE runs common in Word 97-2003 streams
    for m in re.finditer(rb"(?:[\x20-\x7e]\x00){6,}", raw_bytes):
        try:
            text = m.group(0).decode("utf-16-le", errors="ignore").strip()
            if len(text) >= 6 and any(c.isalpha() for c in text):
                chunks.append(text)
        except Exception:
            pass
    # Deduplicate and cap output
    seen = set()
    clean_lines: List[str] = []
    for c in chunks:
        norm = " ".join(c.split())
        if norm not in seen and not norm.lower().startswith(("microsoft word", "normal.dot", "root entry")):
            seen.add(norm)
            clean_lines.append(norm)
        if len(clean_lines) >= 200:
            break
    return clean_lines


try:
    from PIL import Image as _PILImage
except ImportError:
    _PILImage = None


def _media_data_uri(raw_bytes: bytes, media_name: str, max_bytes: int = 8 * 1024 * 1024) -> Optional[str]:
    """Encode an embedded Office image to a safe inline data URI, compressing oversized raster images via Pillow instead of dropping them."""
    if not raw_bytes:
        return None
    mime, _ = mimetypes.guess_type(media_name)
    if not mime or not mime.startswith("image/"):
        if raw_bytes.startswith(b"\x89PNG"):
            mime = "image/png"
        elif raw_bytes.startswith(b"\xff\xd8"):
            mime = "image/jpeg"
        elif raw_bytes.startswith(b"GIF8"):
            mime = "image/gif"
        elif raw_bytes.startswith(b"RIFF") and b"WEBP" in raw_bytes[:16]:
            mime = "image/webp"
        elif raw_bytes.lstrip().startswith((b"<svg", b"<?xml")):
            mime = "image/svg+xml"
        elif raw_bytes.startswith(b"BM"):
            mime = "image/bmp"
        else:
            return None

    # Convert BMP/TIFF or > 2.5MB raster images cleanly with Pillow so high-res screenshots never disappear
    if _PILImage and (len(raw_bytes) > 2500 * 1024 or mime in ("image/bmp", "image/tiff", "image/x-ms-bmp")):
        try:
            with _PILImage.open(io.BytesIO(raw_bytes)) as im:
                if max(im.size) > 2200:
                    im.thumbnail((2200, 2200))
                out = io.BytesIO()
                if im.mode in ("RGBA", "LA", "P"):
                    im.save(out, format="PNG", optimize=True)
                    mime = "image/png"
                else:
                    im.convert("RGB").save(out, format="JPEG", quality=86, optimize=True)
                    mime = "image/jpeg"
                compressed = out.getvalue()
                if compressed:
                    raw_bytes = compressed
        except Exception:
            pass

    if len(raw_bytes) > max_bytes:
        return None
    b64 = base64.b64encode(raw_bytes).decode("ascii")
    return f"data:{mime};base64,{b64}"


def _parse_ooxml_rels(zf: zipfile.ZipFile, rels_path: str) -> Dict[str, Tuple[str, str, str]]:
    """Read OOXML .rels map returning rid -> (type, target, target_mode)."""
    rels: Dict[str, Tuple[str, str, str]] = {}
    if rels_path in zf.namelist():
        try:
            root = ET.fromstring(zf.read(rels_path))
            for rel in root:
                rid = rel.attrib.get("Id", "")
                target = rel.attrib.get("Target", "")
                rtype = rel.attrib.get("Type", "")
                mode = rel.attrib.get("TargetMode", "")
                if rid and target:
                    rels[rid] = (rtype, target, mode)
        except Exception:
            pass
    return rels


def _resolve_zip_target(base_dir: str, target: str) -> str:
    """Resolve relative OOXML relationship target inside a zip archive cleanly."""
    clean = target.replace("\\", "/").lstrip("/")
    if clean.startswith(("word/", "ppt/", "xl/")):
        return clean
    parts = [p for p in f"{base_dir}/{clean}".split("/") if p and p != "."]
    resolved: List[str] = []
    for p in parts:
        if p == "..":
            if resolved:
                resolved.pop()
        else:
            resolved.append(p)
    return "/".join(resolved)


def _parse_docx_numbering(zf: zipfile.ZipFile) -> Dict[str, Dict[int, str]]:
    """Parse word/numbering.xml -> {num_id: {ilvl: 'ol'|'ul'}} with list format metadata."""
    W_NS = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
    if "word/numbering.xml" not in zf.namelist():
        return {}
    try:
        root = ET.fromstring(zf.read("word/numbering.xml"))
        abstracts: Dict[str, Dict[int, str]] = {}
        for abs_el in root.findall(f"{W_NS}abstractNum"):
            aid = abs_el.attrib.get(f"{W_NS}abstractNumId", "")
            lvl_map: Dict[int, str] = {}
            for lvl in abs_el.findall(f"{W_NS}lvl"):
                try:
                    ilvl = int(lvl.attrib.get(f"{W_NS}ilvl", "0"))
                except Exception:
                    ilvl = 0
                num_fmt_el = lvl.find(f"{W_NS}numFmt")
                fmt = (num_fmt_el.attrib.get(f"{W_NS}val", "bullet") if num_fmt_el is not None else "bullet").lower()
                if fmt == "bullet":
                    lvl_map[ilvl] = "ul"
                elif fmt == "lowerletter":
                    lvl_map[ilvl] = "ol:a"
                elif fmt == "upperletter":
                    lvl_map[ilvl] = "ol:A"
                elif fmt == "lowerroman":
                    lvl_map[ilvl] = "ol:i"
                elif fmt == "upperroman":
                    lvl_map[ilvl] = "ol:I"
                else:
                    lvl_map[ilvl] = "ol:1"
            if aid:
                abstracts[aid] = lvl_map
        num_map: Dict[str, Dict[int, str]] = {}
        for num_el in root.findall(f"{W_NS}num"):
            nid = num_el.attrib.get(f"{W_NS}numId", "")
            abs_ref = num_el.find(f"{W_NS}abstractNumId")
            aid = abs_ref.attrib.get(f"{W_NS}val", "") if abs_ref is not None else ""
            if nid and aid in abstracts:
                num_map[nid] = abstracts[aid]
        return num_map
    except Exception:
        return {}


_DOCX_HIGHLIGHT_MAP = {
    "yellow": "#FEF08A",
    "green": "#BBF7D0",
    "cyan": "#A5F3FC",
    "magenta": "#F5D0FE",
    "blue": "#BFDBFE",
    "red": "#FECACA",
    "darkblue": "#1E3A8A",
    "darkcyan": "#164E63",
    "darkgreen": "#14532D",
    "darkmagenta": "#701A75",
    "darkred": "#7F1D1D",
    "darkyellow": "#854D0E",
    "darkgray": "#475569",
    "lightgray": "#E2E8F0",
    "black": "#0F172A",
}


def _parse_docx_with_stdlib_zip(file_path: str) -> List[str]:
    """
    Comprehensive OOXML (.docx) zipfile + XML parser.
    Preserves headers, footers, footnotes, endnotes, headings, ordered & bulleted lists,
    inline colors/highlights/sizes/bold/italic/underline/strike/sup/sub, alignment,
    hyperlinks, tables (colspan/rowspan/headers/shading), text boxes (txbxContent),
    tracked insertions (<w:ins>), VML + DrawingML images without dropping screenshots.
    """
    W_NS = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
    R_NS = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}"
    A_NS = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
    V_NS = "{urn:schemas-microsoft-com:vml}"
    MC_NS = "{http://schemas.openxmlformats.org/markup-compatibility/2006}"
    REL_IMG_NS = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}embed"
    REL_VML_NS = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id"

    html_blocks: List[str] = []
    total_img_bytes = 0
    max_total_img_bytes = 32 * 1024 * 1024

    with zipfile.ZipFile(file_path, "r") as zf:
        if "word/document.xml" not in zf.namelist():
            return []

        doc_rels = _parse_ooxml_rels(zf, "word/_rels/document.xml.rels")
        num_map = _parse_docx_numbering(zf)

        def _embed_image_by_rid(rid: str, rels_dict: Dict[str, Tuple[str, str, str]], base_dir: str = "word") -> Optional[str]:
            nonlocal total_img_bytes
            if not rid or rid not in rels_dict:
                return None
            _, target, mode = rels_dict[rid]
            if mode.lower() == "external" and target.startswith(("http://", "https://")):
                return (
                    f'<img src="{_html.escape(target, quote=True)}" alt="External Image" '
                    'style="max-width:100%;height:auto;border-radius:6px;margin:8px 0;display:block;" />'
                )
            if total_img_bytes >= max_total_img_bytes:
                return None
            img_target = _resolve_zip_target(base_dir, target)
            if img_target not in zf.namelist():
                alt_target = f"word/{target.lstrip('/')}"
                if alt_target in zf.namelist():
                    img_target = alt_target
                else:
                    return None
            raw_img = zf.read(img_target)
            data_uri = _media_data_uri(raw_img, img_target)
            if not data_uri:
                return None
            total_img_bytes += len(raw_img)
            return (
                f'<img src="{data_uri}" alt="{_html.escape(os.path.basename(img_target))}" '
                'style="max-width:100%;height:auto;border-radius:6px;margin:8px 0;display:block;" />'
            )

        def _render_paragraph(
            p_el: ET.Element,
            rels_dict: Dict[str, Tuple[str, str, str]],
            base_dir: str = "word",
        ) -> Optional[Tuple[str, Optional[str]]]:
            """Return (html_tag_string, list_kind_or_None)."""
            p_pr = p_el.find(f"{W_NS}pPr")
            style_val = ""
            list_kind: Optional[str] = None
            ilvl = 0
            align_css = ""
            if p_pr is not None:
                ps = p_pr.find(f"{W_NS}pStyle")
                if ps is not None:
                    style_val = (ps.attrib.get(f"{W_NS}val") or "").lower()
                jc = p_pr.find(f"{W_NS}jc")
                if jc is not None:
                    jc_val = (jc.attrib.get(f"{W_NS}val") or "").lower()
                    if jc_val in ("center", "right", "left"):
                        align_css = f"text-align:{jc_val};"
                    elif jc_val == "both":
                        align_css = "text-align:justify;"
                num_pr = p_pr.find(f"{W_NS}numPr")
                if num_pr is not None:
                    il_el = num_pr.find(f"{W_NS}ilvl")
                    nid_el = num_pr.find(f"{W_NS}numId")
                    try:
                        ilvl = int(il_el.attrib.get(f"{W_NS}val", "0")) if il_el is not None else 0
                    except Exception:
                        ilvl = 0
                    nid = nid_el.attrib.get(f"{W_NS}val", "") if nid_el is not None else ""
                    if nid != "0":
                        list_kind = num_map.get(nid, {}).get(ilvl, "ul")

            parts: List[str] = []
            extra_blocks: List[str] = []

            def _extract_media_in_run(r_el: ET.Element):
                seen_rids = set()
                # Prefer mc:Choice to avoid rendering both DrawingML Choice and VML Fallback twice
                for blip in r_el.iter(f"{A_NS}blip"):
                    embed_rid = blip.attrib.get(REL_IMG_NS) or blip.attrib.get(f"{R_NS}embed")
                    if embed_rid and embed_rid not in seen_rids:
                        seen_rids.add(embed_rid)
                        img_tag = _embed_image_by_rid(embed_rid, rels_dict, base_dir)
                        if img_tag:
                            parts.append(img_tag)
                if not seen_rids:
                    for v_img in r_el.iter(f"{V_NS}imagedata"):
                        v_rid = v_img.attrib.get(REL_VML_NS) or v_img.attrib.get(f"{R_NS}id")
                        if v_rid and v_rid not in seen_rids:
                            seen_rids.add(v_rid)
                            img_tag = _embed_image_by_rid(v_rid, rels_dict, base_dir)
                            if img_tag:
                                parts.append(img_tag)

            def _render_run(r_el: ET.Element, target_parts: List[str]):
                _extract_media_in_run(r_el)
                # Extract textboxes inside drawings/shapes so callout text isn't invisible
                for txbx in r_el.iter(f"{W_NS}txbxContent"):
                    for tp in txbx.findall(f"{W_NS}p"):
                        res = _render_paragraph(tp, rels_dict, base_dir)
                        if res and res[0]:
                            extra_blocks.append(f"<blockquote>{res[0]}</blockquote>")

                # Walk run children in order for exact tabs, line breaks, page breaks, text, footnote refs
                run_buf: List[str] = []
                has_page_break = False
                for rc in r_el:
                    if rc.tag == f"{W_NS}t" or rc.tag == f"{W_NS}delText":
                        if rc.text:
                            run_buf.append(_html.escape(rc.text))
                    elif rc.tag == f"{W_NS}tab":
                        run_buf.append("&emsp;")
                    elif rc.tag == f"{W_NS}br":
                        if (rc.attrib.get(f"{W_NS}type") or "").lower() == "page":
                            has_page_break = True
                        else:
                            run_buf.append("<br/>")
                    elif rc.tag == f"{W_NS}cr":
                        run_buf.append("<br/>")
                    elif rc.tag == f"{W_NS}footnoteReference":
                        fn_id = rc.attrib.get(f"{W_NS}id", "")
                        if fn_id and not fn_id.startswith("-"):
                            run_buf.append(f"<sup>[{_html.escape(fn_id)}]</sup>")
                    elif rc.tag == f"{W_NS}endnoteReference":
                        en_id = rc.attrib.get(f"{W_NS}id", "")
                        if en_id and not en_id.startswith("-"):
                            run_buf.append(f"<sup>[n{_html.escape(en_id)}]</sup>")

                if has_page_break:
                    extra_blocks.append('<hr class="page-break" />')

                joined_run = "".join(run_buf)
                if not joined_run:
                    return

                r_pr = r_el.find(f"{W_NS}rPr")
                if r_pr is not None:
                    b_el = r_pr.find(f"{W_NS}b")
                    if b_el is not None and (b_el.attrib.get(f"{W_NS}val") or "true").lower() not in ("0", "false"):
                        joined_run = f"<b>{joined_run}</b>"
                    i_el = r_pr.find(f"{W_NS}i")
                    if i_el is not None and (i_el.attrib.get(f"{W_NS}val") or "true").lower() not in ("0", "false"):
                        joined_run = f"<i>{joined_run}</i>"
                    if r_pr.find(f"{W_NS}u") is not None:
                        u_val = (r_pr.find(f"{W_NS}u").attrib.get(f"{W_NS}val") or "single").lower()
                        if u_val != "none":
                            joined_run = f"<u>{joined_run}</u>"
                    if r_pr.find(f"{W_NS}strike") is not None or r_pr.find(f"{W_NS}dstrike") is not None:
                        joined_run = f"<s>{joined_run}</s>"
                    va_el = r_pr.find(f"{W_NS}vertAlign")
                    if va_el is not None:
                        va_val = (va_el.attrib.get(f"{W_NS}val") or "").lower()
                        if va_val == "superscript":
                            joined_run = f"<sup>{joined_run}</sup>"
                        elif va_val == "subscript":
                            joined_run = f"<sub>{joined_run}</sub>"

                    span_styles: List[str] = []
                    col_el = r_pr.find(f"{W_NS}color")
                    if col_el is not None:
                        hex_col = (col_el.attrib.get(f"{W_NS}val") or "").strip()
                        if hex_col and hex_col.lower() not in ("auto", "ffffff", "fff") and re.match(r"^[0-9a-fA-F]{6}$", hex_col):
                            span_styles.append(f"color:#{hex_col}")
                    hl_el = r_pr.find(f"{W_NS}highlight")
                    if hl_el is not None:
                        hl_name = (hl_el.attrib.get(f"{W_NS}val") or "").lower()
                        if hl_name in _DOCX_HIGHLIGHT_MAP:
                            span_styles.append(f"background-color:{_DOCX_HIGHLIGHT_MAP[hl_name]}")
                    sz_el = r_pr.find(f"{W_NS}sz")
                    if sz_el is not None:
                        try:
                            pt = float(sz_el.attrib.get(f"{W_NS}val", "0")) / 2.0
                            if 8.0 <= pt <= 48.0 and abs(pt - 11.0) > 1.0:
                                span_styles.append(f"font-size:{pt:.1f}pt")
                        except Exception:
                            pass
                    if span_styles:
                        joined_run = f'<span style="{";".join(span_styles)}">{joined_run}</span>'

                target_parts.append(joined_run)

            def _walk_runs(parent_el: ET.Element):
                for child in parent_el:
                    if child.tag == f"{W_NS}hyperlink":
                        rid = child.attrib.get(f"{R_NS}id", "")
                        href = rels_dict.get(rid, ("", "", ""))[1] if rid in rels_dict else ""
                        inner_parts: List[str] = []
                        for r_child in child.findall(f"{W_NS}r"):
                            _render_run(r_child, inner_parts)
                        link_text = "".join(inner_parts)
                        if link_text:
                            if href and href.startswith(("http://", "https://", "mailto:")):
                                parts.append(f'<a href="{_html.escape(href, quote=True)}" target="_blank" rel="noopener">{link_text}</a>')
                            else:
                                parts.append(link_text)
                    elif child.tag == f"{W_NS}r":
                        _render_run(child, parts)
                    elif child.tag == f"{MC_NS}AlternateContent":
                        choice = child.find(f"{MC_NS}Choice") or child.find(f"{MC_NS}Fallback")
                        if choice is not None:
                            _walk_runs(choice)
                    elif child.tag in (f"{W_NS}ins", f"{W_NS}smartTag", f"{W_NS}fldSimple"):
                        _walk_runs(child)
                    elif child.tag == f"{W_NS}sdt":
                        sdt_content = child.find(f"{W_NS}sdtContent")
                        if sdt_content is not None:
                            _walk_runs(sdt_content)

            _walk_runs(p_el)
            joined = "".join(parts).strip()
            style_attr = f' style="{align_css}"' if align_css else ""

            main_html = ""
            if joined:
                if "heading1" in style_val or style_val == "title" or "heading 1" in style_val:
                    main_html = f"<h1{style_attr}>{joined}</h1>"
                elif "heading2" in style_val or style_val == "subtitle" or "heading 2" in style_val:
                    main_html = f"<h2{style_attr}>{joined}</h2>"
                elif "heading3" in style_val or "heading 3" in style_val:
                    main_html = f"<h3{style_attr}>{joined}</h3>"
                elif "heading4" in style_val or "heading 4" in style_val:
                    main_html = f"<h4{style_attr}>{joined}</h4>"
                elif list_kind or "list" in style_val or "bullet" in style_val:
                    eff_kind = list_kind or "ul"
                    pad_css = f' style="margin-left:{ilvl * 20}px;{align_css}"' if (ilvl > 0 or align_css) else ""
                    main_html = f"<li{pad_css}>{joined}</li>"
                    return (main_html + "".join(extra_blocks), eff_kind)
                elif "quote" in style_val:
                    main_html = f"<blockquote{style_attr}>{joined}</blockquote>"
                else:
                    main_html = f"<p{style_attr}>{joined}</p>"
            elif extra_blocks:
                return ("".join(extra_blocks), None)
            else:
                return None

            return (main_html + "".join(extra_blocks), None)

        def _render_table(
            tbl_el: ET.Element,
            rels_dict: Dict[str, Tuple[str, str, str]],
            base_dir: str = "word",
        ) -> Optional[str]:
            rows_html: List[str] = []
            for r_idx, row_el in enumerate(tbl_el.findall(f"{W_NS}tr")):
                tr_pr = row_el.find(f"{W_NS}trPr")
                is_header_row = (tr_pr is not None and tr_pr.find(f"{W_NS}tblHeader") is not None)
                cell_tag = "th" if is_header_row else "td"
                cells_html: List[str] = []
                for cell_el in row_el.findall(f"{W_NS}tc"):
                    tc_pr = cell_el.find(f"{W_NS}tcPr")
                    colspan_attr = ""
                    cell_bg_css = ""
                    if tc_pr is not None:
                        gs = tc_pr.find(f"{W_NS}gridSpan")
                        if gs is not None:
                            try:
                                span_n = int(gs.attrib.get(f"{W_NS}val", "1"))
                                if span_n > 1:
                                    colspan_attr = f' colspan="{span_n}"'
                            except Exception:
                                pass
                        vm = tc_pr.find(f"{W_NS}vMerge")
                        if vm is not None and (vm.attrib.get(f"{W_NS}val") or "continue").lower() != "restart":
                            # Vertical continuation cell: render slim empty merge marker so row grid stays aligned
                            pass
                        shd = tc_pr.find(f"{W_NS}shd")
                        if shd is not None:
                            fill_hex = (shd.attrib.get(f"{W_NS}fill") or "").strip()
                            if fill_hex and fill_hex.lower() not in ("auto", "ffffff") and re.match(r"^[0-9a-fA-F]{6}$", fill_hex):
                                cell_bg_css = f' style="background-color:#{fill_hex};"'
                    cell_parts: List[str] = []
                    for c_child in cell_el:
                        if c_child.tag == f"{W_NS}p":
                            rendered = _render_paragraph(c_child, rels_dict, base_dir)
                            if rendered and rendered[0]:
                                cell_parts.append(re.sub(r"</?p[^>]*>", "", rendered[0]))
                        elif c_child.tag == f"{W_NS}tbl":
                            nested = _render_table(c_child, rels_dict, base_dir)
                            if nested:
                                cell_parts.append(nested)
                    cells_html.append(f"<{cell_tag}{colspan_attr}{cell_bg_css}>{'<br/>'.join(cell_parts)}</{cell_tag}>")
                if cells_html:
                    rows_html.append(f"<tr>{''.join(cells_html)}</tr>")
            return f"<table class='doc-table'>{''.join(rows_html)}</table>" if rows_html else None

        def _parse_part_blocks(xml_path: str, rels_dict: Dict[str, Tuple[str, str, str]]) -> List[Tuple[str, Optional[str]]]:
            out: List[Tuple[str, Optional[str]]] = []
            if xml_path not in zf.namelist():
                return out
            root_el = ET.fromstring(zf.read(xml_path))
            container = root_el.find(f"{W_NS}body") if xml_path == "word/document.xml" else root_el
            if container is None:
                return out

            def _walk(cont: ET.Element):
                for el in cont:
                    if el.tag == f"{W_NS}p":
                        res = _render_paragraph(el, rels_dict, "word")
                        if res:
                            out.append(res)
                    elif el.tag == f"{W_NS}tbl":
                        res = _render_table(el, rels_dict, "word")
                        if res:
                            out.append((res, None))
                    elif el.tag in (f"{W_NS}sdt", f"{W_NS}ins"):
                        sub = el.find(f"{W_NS}sdtContent") if el.tag == f"{W_NS}sdt" else el
                        if sub is not None:
                            _walk(sub)
            _walk(container)
            return out

        def _group_list_blocks(raw_items: List[Tuple[str, Optional[str]]]) -> List[str]:
            grouped_out: List[str] = []
            active_list: Optional[str] = None
            for block_html, list_kind in raw_items:
                if list_kind:
                    if active_list != list_kind:
                        if active_list:
                            grouped_out.append("</ol>" if active_list.startswith("ol") else "</ul>")
                        if list_kind.startswith("ol:"):
                            ol_type = list_kind.split(":", 1)[1]
                            grouped_out.append(f'<ol type="{ol_type}">')
                        else:
                            grouped_out.append("<ul>")
                        active_list = list_kind
                    grouped_out.append(block_html)
                else:
                    if active_list:
                        grouped_out.append("</ol>" if active_list.startswith("ol") else "</ul>")
                        active_list = None
                    grouped_out.append(block_html)
            if active_list:
                grouped_out.append("</ol>" if active_list.startswith("ol") else "</ul>")
            return grouped_out

        # 1. Non-empty Running Headers
        header_files = sorted(n for n in zf.namelist() if re.match(r"^word/header\d*\.xml$", n))
        header_parts: List[str] = []
        for hf in header_files:
            h_rels = _parse_ooxml_rels(zf, f"word/_rels/{os.path.basename(hf)}.rels") or doc_rels
            hb = _group_list_blocks(_parse_part_blocks(hf, h_rels))
            if hb:
                header_parts.extend(hb)
        if header_parts:
            html_blocks.append(f'<div class="doc-running-header">{"".join(header_parts)}</div>')

        # 2. Main Document Body
        body_blocks = _group_list_blocks(_parse_part_blocks("word/document.xml", doc_rels))
        html_blocks.extend(body_blocks)

        # 3. Footnotes & Endnotes (if any real notes exist)
        notes_html: List[str] = []
        for note_file, note_tag, label_pfx in (
            ("word/footnotes.xml", f"{W_NS}footnote", ""),
            ("word/endnotes.xml", f"{W_NS}endnote", "n"),
        ):
            if note_file in zf.namelist():
                try:
                    fn_root = ET.fromstring(zf.read(note_file))
                    for fn_el in fn_root.findall(note_tag):
                        nid = fn_el.attrib.get(f"{W_NS}id", "")
                        if not nid or nid.startswith("-") or nid in ("0", "1"):
                            # id <= 0 are separator/continuation markers
                            if not any((t.text or "").strip() for t in fn_el.iter(f"{W_NS}t")):
                                continue
                            if nid.startswith("-"):
                                continue
                        fn_txt_parts: List[str] = []
                        for fp in fn_el.findall(f"{W_NS}p"):
                            res = _render_paragraph(fp, doc_rels, "word")
                            if res and res[0]:
                                fn_txt_parts.append(re.sub(r"</?p[^>]*>", "", res[0]))
                        joined_fn = " ".join(fn_txt_parts).strip()
                        if joined_fn:
                            notes_html.append(f"<div><sup>[{label_pfx}{_html.escape(nid)}]</sup> {joined_fn}</div>")
                except Exception:
                    pass
        if notes_html:
            html_blocks.append(f'<section class="doc-footnotes"><h4>Footnotes &amp; Notes</h4>{"".join(notes_html)}</section>')

        # 4. Non-empty Running Footers
        footer_files = sorted(n for n in zf.namelist() if re.match(r"^word/footer\d*\.xml$", n))
        footer_parts: List[str] = []
        for ff in footer_files:
            f_rels = _parse_ooxml_rels(zf, f"word/_rels/{os.path.basename(ff)}.rels") or doc_rels
            fb = _group_list_blocks(_parse_part_blocks(ff, f_rels))
            if fb:
                footer_parts.extend(fb)
        if footer_parts:
            html_blocks.append(f'<div class="doc-running-footer">{"".join(footer_parts)}</div>')

    return html_blocks


def parse_docx_file_result(
    file_path: Optional[str],
    fallback_title: str,
    fallback_content: Optional[str] = None,
    storage_expected: bool = False,
) -> Tuple[str, bool]:
    """
    Parse a .docx, .doc, or HTML/text file into semantic rich HTML for the document editor.
    Returns (html_content, is_placeholder) so missing/corrupted files never render raw binary
    or masquerade hardcoded dummy text as real content.
    """
    html_paragraphs: List[str] = []
    if file_path and os.path.exists(file_path):
        try:
            with open(file_path, "rb") as f:
                raw_head = f.read(4096)
            sig = raw_head[:4]
            if sig in (b"PK\x03\x04", b"PK\x05\x06"):
                # Authentic OOXML package (.docx): use stdlib XML parser (handles images + links + tables + SDTs cleanly)
                # and fall back to python-docx if needed.
                try:
                    html_paragraphs = _parse_docx_with_stdlib_zip(file_path)
                except Exception as zip_err:
                    logger.warning(f"Stdlib DOCX XML parse warning for {file_path}: {zip_err}")
                    html_paragraphs = []

                if not html_paragraphs:
                    docx_mod = _get_docx()
                    if docx_mod:
                        try:
                            d = docx_mod.Document(file_path)
                            for p in d.paragraphs:
                                text = p.text.strip()
                                if not text:
                                    continue
                                s_name = (p.style.name if p.style else "").lower()
                                if "heading 1" in s_name or "title" in s_name:
                                    html_paragraphs.append(f"<h1>{_html.escape(text)}</h1>")
                                elif "heading 2" in s_name:
                                    html_paragraphs.append(f"<h2>{_html.escape(text)}</h2>")
                                elif "heading 3" in s_name:
                                    html_paragraphs.append(f"<h3>{_html.escape(text)}</h3>")
                                elif "bullet" in s_name or "list" in s_name:
                                    html_paragraphs.append(f"<li>{_html.escape(text)}</li>")
                                else:
                                    run_html = []
                                    for run in p.runs:
                                        r_text = run.text
                                        if not r_text:
                                            continue
                                        r_esc = _html.escape(r_text)
                                        if run.bold:
                                            r_esc = f"<b>{r_esc}</b>"
                                        if run.italic:
                                            r_esc = f"<i>{r_esc}</i>"
                                        if run.underline:
                                            r_esc = f"<u>{r_esc}</u>"
                                        run_html.append(r_esc)
                                    joined = "".join(run_html) if run_html else _html.escape(text)
                                    html_paragraphs.append(f"<p>{joined}</p>")
                            for tbl in d.tables:
                                rows_html = []
                                for row in tbl.rows:
                                    cells = [f"<td>{_html.escape(c.text.strip())}</td>" for c in row.cells]
                                    rows_html.append(f"<tr>{''.join(cells)}</tr>")
                                if rows_html:
                                    html_paragraphs.append(f"<table class='doc-table'>{''.join(rows_html)}</table>")
                        except Exception as docx_err:
                            logger.warning(f"python-docx parse warning for {file_path}: {docx_err}")

                if not html_paragraphs:
                    # Legitimate empty .docx vs unreadable package check
                    try:
                        with zipfile.ZipFile(file_path, "r") as zchk:
                            if "word/document.xml" in zchk.namelist():
                                return (f"<h1>{_html.escape(fallback_title or 'Document')}</h1><p></p>", False)
                    except Exception:
                        pass
                    return (
                        f"<h1>{_html.escape(fallback_title or 'Document')}</h1>"
                        "<p><strong>Notice:</strong> This Word package could not be rendered inline. "
                        "Use the <em>Export (.docx)</em> / <em>Download</em> button to open the original file.</p>",
                        True,
                    )
            elif sig == b"\xd0\xcf\x11\xe0":
                with open(file_path, "rb") as f:
                    ole_lines = _extract_ole_readable_text(f.read())
                html_paragraphs.append(
                    "<blockquote>Legacy Microsoft Word (.doc) binary document preview. "
                    "Use Download for full original formatting.</blockquote>"
                )
                for line in ole_lines:
                    html_paragraphs.append(f"<p>{_html.escape(line)}</p>")
                if not ole_lines:
                    return (
                        f"<h1>{_html.escape(fallback_title or 'Document')}</h1>"
                        "<p>This legacy <code>.doc</code> binary file cannot be converted inline. "
                        "Please click <em>Download</em> to open the original document.</p>",
                        True,
                    )
            elif _is_binary_bytes(raw_head):
                return (
                    f"<h1>{_html.escape(fallback_title or 'Document')}</h1>"
                    "<p><strong>Binary File Notice:</strong> This file format cannot be displayed as plain text. "
                    "Please click <em>Download</em> to view the original file.</p>",
                    True,
                )
            else:
                with open(file_path, "r", encoding="utf-8", errors="replace") as f:
                    raw_text = f.read().strip()
                if raw_text:
                    if "<p>" in raw_text or "<h1>" in raw_text or "<div>" in raw_text:
                        html_paragraphs.append(raw_text)
                    else:
                        for line in raw_text.splitlines():
                            line_s = line.strip()
                            if line_s:
                                html_paragraphs.append(f"<p>{_html.escape(line_s)}</p>")
        except Exception as e:
            logger.warning(f"Error reading docx/text file {file_path}: {e}")

    if not html_paragraphs and fallback_content:
        if "<p>" in fallback_content or "<h1>" in fallback_content:
            html_paragraphs.append(fallback_content)
        else:
            for line in fallback_content.splitlines():
                if line.strip():
                    html_paragraphs.append(f"<p>{_html.escape(line.strip())}</p>")

    if not html_paragraphs:
        title_esc = _html.escape(fallback_title or "Document")
        if storage_expected:
            return (
                f"<h1>{title_esc}</h1>"
                "<blockquote><strong>File Not Found on Storage:</strong> The uploaded file for this document "
                "could not be located on server storage. Please upload a new version or re-upload the document.</blockquote>",
                True,
            )
        return (f"<h1>{title_esc}</h1><p></p>", False)

    return ("\n".join(html_paragraphs), False)


def parse_docx_file(file_path: Optional[str], fallback_title: str, fallback_content: Optional[str] = None) -> str:
    """Parse a .docx file or HTML/text fallback into semantic rich HTML for the document editor."""
    html_out, _ = parse_docx_file_result(file_path, fallback_title, fallback_content)
    return html_out


def _parse_pptx_with_stdlib_zip(file_path: str) -> List[Dict[str, Any]]:
    """Comprehensive OOXML (.pptx) parser extracting text frames, tables, embedded slide images, and speaker notes."""
    A_NS = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
    P_NS = "{http://schemas.openxmlformats.org/presentationml/2006/main}"
    R_NS = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}"
    REL_IMG_NS = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}embed"

    slides: List[Dict[str, Any]] = []
    with zipfile.ZipFile(file_path, "r") as zf:
        slide_files = [
            name for name in zf.namelist()
            if re.match(r"^ppt/slides/slide(\d+)\.xml$", name)
        ]
        slide_files.sort(key=lambda n: int(re.search(r"slide(\d+)\.xml$", n).group(1)))
        for idx, sfile in enumerate(slide_files):
            s_num_m = re.search(r"slide(\d+)\.xml$", sfile)
            s_num = s_num_m.group(1) if s_num_m else str(idx + 1)
            root = ET.fromstring(zf.read(sfile))
            s_rels = _parse_ooxml_rels(zf, f"ppt/slides/_rels/slide{s_num}.xml.rels")

            texts: List[str] = []
            for p_el in root.iter(f"{A_NS}p"):
                # Skip paragraphs inside tables so table cells don't duplicate into bullets
                line = "".join((t.text or "") for t in p_el.iter(f"{A_NS}t")).strip()
                if line:
                    texts.append(line)

            # Extract slide tables (<a:tbl>) cleanly
            slide_tables: List[List[List[str]]] = []
            table_texts_set = set()
            for tbl_el in root.iter(f"{A_NS}tbl"):
                t_rows: List[List[str]] = []
                for tr_el in tbl_el.findall(f"{A_NS}tr"):
                    t_cells: List[str] = []
                    for tc_el in tr_el.findall(f"{A_NS}tc"):
                        cell_txt = " ".join(
                            "".join((t.text or "") for t in p_el.iter(f"{A_NS}t")).strip()
                            for p_el in tc_el.iter(f"{A_NS}p")
                        ).strip()
                        if cell_txt:
                            table_texts_set.add(cell_txt)
                        t_cells.append(cell_txt)
                    if t_cells:
                        t_rows.append(t_cells)
                if t_rows:
                    slide_tables.append(t_rows)

            if table_texts_set:
                texts = [t for t in texts if t not in table_texts_set]

            # Extract embedded slide images (<a:blip r:embed="...">)
            slide_images: List[Dict[str, str]] = []
            seen_rids = set()
            for blip in root.iter(f"{A_NS}blip"):
                rid = blip.attrib.get(REL_IMG_NS) or blip.attrib.get(f"{R_NS}embed")
                if rid and rid not in seen_rids and rid in s_rels:
                    seen_rids.add(rid)
                    _, target, _ = s_rels[rid]
                    img_path = _resolve_zip_target("ppt/slides", target)
                    if img_path in zf.namelist():
                        duri = _media_data_uri(zf.read(img_path), img_path)
                        if duri:
                            slide_images.append({"name": os.path.basename(img_path), "data_uri": duri})

            title = texts[0] if texts else f"Slide {idx + 1}"
            subtitle = texts[1] if (idx == 0 and len(texts) > 1) else ""
            bullets = texts[2:] if (idx == 0 and len(texts) > 2) else (texts[1:] if len(texts) > 1 else [])
            notes = ""
            notes_path = f"ppt/notesSlides/notesSlide{s_num}.xml"
            if notes_path in zf.namelist():
                try:
                    n_root = ET.fromstring(zf.read(notes_path))
                    notes = "\n".join(
                        "".join((t.text or "") for t in p_el.iter(f"{A_NS}t")).strip()
                        for p_el in n_root.iter(f"{A_NS}p")
                    ).strip()
                except Exception:
                    pass
            slides.append({
                "id": idx + 1,
                "title": title,
                "subtitle": subtitle,
                "bullets": bullets,
                "tables": slide_tables,
                "images": slide_images,
                "notes": notes,
                "layout": "title" if (idx == 0 and not slide_images and not slide_tables) else "bullets",
            })
    return slides


def parse_pptx_file_result(
    file_path: Optional[str],
    fallback_title: str,
    storage_expected: bool = False,
) -> Tuple[List[Dict[str, Any]], bool]:
    """Parse a .pptx presentation file into structured slide objects (text, tables, images, notes), returning (slides, is_placeholder)."""
    slides: List[Dict[str, Any]] = []
    if file_path and os.path.exists(file_path):
        try:
            with open(file_path, "rb") as f:
                sig = f.read(4)
            if sig == b"PK\x03\x04":
                pptx_mod = _get_pptx()
                if pptx_mod:
                    prs = pptx_mod.Presentation(file_path)
                    for idx, slide in enumerate(prs.slides):
                        title = ""
                        subtitle = ""
                        bullets: List[str] = []
                        slide_tables: List[List[List[str]]] = []
                        slide_images: List[Dict[str, str]] = []
                        notes = ""

                        if slide.shapes.title and slide.shapes.title.text:
                            title = slide.shapes.title.text.strip()

                        for shape in slide.shapes:
                            if shape == slide.shapes.title:
                                continue
                            if getattr(shape, "has_table", False):
                                t_rows = []
                                for row in shape.table.rows:
                                    t_rows.append([cell.text.strip() for cell in row.cells])
                                if t_rows:
                                    slide_tables.append(t_rows)
                            elif getattr(shape, "shape_type", None) == 13:  # MSO_SHAPE_TYPE.PICTURE
                                try:
                                    blob = shape.image.blob
                                    fname = shape.image.filename or f"slide_{idx+1}_img.png"
                                    duri = _media_data_uri(blob, fname)
                                    if duri:
                                        slide_images.append({"name": os.path.basename(fname), "data_uri": duri})
                                except Exception:
                                    pass
                            elif shape.has_text_frame:
                                for p in shape.text_frame.paragraphs:
                                    text = p.text.strip()
                                    if text:
                                        if not subtitle and idx == 0:
                                            subtitle = text
                                        else:
                                            bullets.append(text)

                        if slide.has_notes_slide and slide.notes_slide.notes_text_frame:
                            notes = slide.notes_slide.notes_text_frame.text.strip()

                        slides.append({
                            "id": idx + 1,
                            "title": title or f"Slide {idx + 1}",
                            "subtitle": subtitle,
                            "bullets": bullets,
                            "tables": slide_tables,
                            "images": slide_images,
                            "notes": notes,
                            "layout": "title" if (idx == 0 and not slide_images and not slide_tables) else "bullets"
                        })
                if not slides:
                    slides = _parse_pptx_with_stdlib_zip(file_path)
        except Exception as e:
            logger.warning(f"Error parsing PPTX {file_path}: {e}")
            try:
                slides = _parse_pptx_with_stdlib_zip(file_path)
            except Exception:
                slides = []

    if not slides:
        title = fallback_title or "Presentation"
        if storage_expected:
            return ([{
                "id": 1,
                "title": title,
                "subtitle": "Presentation file could not be loaded from storage. Please download or re-upload.",
                "bullets": [],
                "tables": [],
                "images": [],
                "notes": "",
                "layout": "title"
            }], True)
        return ([{
            "id": 1,
            "title": title,
            "subtitle": "",
            "bullets": [],
            "tables": [],
            "images": [],
            "notes": "",
            "layout": "title"
        }], False)
    return (slides, False)


def parse_pptx_file(file_path: Optional[str], fallback_title: str) -> List[Dict[str, Any]]:
    """Parse a .pptx presentation file into structured slide objects."""
    slides, _ = parse_pptx_file_result(file_path, fallback_title)
    return slides


def _xlsx_color_hex(color_obj: Any) -> Optional[str]:
    """Safely extract 6-char hex RGB color from openpyxl color object."""
    if not color_obj:
        return None
    try:
        rgb = getattr(color_obj, "rgb", None)
        if isinstance(rgb, str) and len(rgb) >= 6 and getattr(color_obj, "type", "") == "rgb":
            hex6 = rgb[-6:]
            if hex6 not in ("000000", "FFFFFF") or len(rgb) == 8:
                if rgb == "00000000":
                    return None
                return f"#{hex6}"
    except Exception:
        pass
    return None


def parse_file_to_sheets(
    file_path: Optional[str],
    file_type: str,
    fallback_content: Optional[str] = None,
    fallback_title: str = "Document",
    storage_expected: bool = False,
) -> Dict[str, Any]:
    """Parse local document, presentation, spreadsheet, PDF, or image into structured editor data."""
    ft = (file_type or "").upper()
    lower_path = (file_path or "").lower()

    # 1. Presentations (.pptx, .ppt)
    if "PPT" in ft or lower_path.endswith((".pptx", ".ppt")):
        slides, is_ph = parse_pptx_file_result(file_path, fallback_title, storage_expected=storage_expected)
        return {
            "type": "presentation",
            "file_type": "PPTX",
            "title": fallback_title,
            "slides": slides,
            "_is_placeholder": is_ph,
        }

    # 2. Images (.png, .jpg, .jpeg, .webp, .gif)
    if any(k in ft for k in ("PNG", "JPG", "JPEG", "WEBP", "GIF", "IMAGE")) or lower_path.endswith(
        (".png", ".jpg", ".jpeg", ".webp", ".gif")
    ):
        return {
            "type": "image",
            "file_type": ft or "IMAGE",
            "title": fallback_title,
            "file_path": file_path,
        }

    # 3. PDF Documents
    if "PDF" in ft or lower_path.endswith(".pdf"):
        return {
            "type": "pdf",
            "file_type": "PDF",
            "title": fallback_title,
            "file_path": file_path,
        }

    # 4. CSV / TSV handling (auto-sniff delimiter)
    if "CSV" in ft or "TSV" in ft or lower_path.endswith((".csv", ".tsv")):
        rows: List[List[str]] = []
        delim = "\t" if lower_path.endswith(".tsv") else ","
        if file_path and os.path.exists(file_path):
            try:
                with open(file_path, "rb") as fb:
                    head = fb.read(4096)
                if not _is_binary_bytes(head):
                    with open(file_path, "r", encoding="utf-8-sig", errors="replace") as f:
                        sample = f.read(4096)
                        f.seek(0)
                        try:
                            dialect = csv.Sniffer().sniff(sample, delimiters=",\t;|")
                            delim = dialect.delimiter
                        except Exception:
                            pass
                        reader = csv.reader(f, delimiter=delim)
                        for r in reader:
                            rows.append(r)
            except Exception as e:
                logger.warning(f"Error reading CSV {file_path}: {e}")
        elif fallback_content:
            reader = csv.reader(io.StringIO(fallback_content), delimiter=delim)
            for r in reader:
                rows.append(r)

        if not rows:
            rows = [[""] * 8 for _ in range(15)]
        max_cols = max(max((len(r) for r in rows), default=8), 8)
        for r in rows:
            if len(r) < max_cols:
                r.extend([""] * (max_cols - len(r)))

        return {
            "type": "spreadsheet",
            "file_type": "TSV" if lower_path.endswith(".tsv") else "CSV",
            "title": fallback_title,
            "sheets": [
                {
                    "name": "Sheet1",
                    "rows_count": len(rows),
                    "cols_count": max_cols,
                    "data": rows,
                    "styles": {},
                    "merges": [],
                    "col_widths": {},
                    "freeze_rows": 1 if len(rows) > 1 else 0,
                }
            ]
        }

    # 5. XLSX / XLS handling (preserving formulas, cell styling, merges, column widths, frozen panes)
    if "XLS" in ft or "SHEET" in ft or lower_path.endswith((".xlsx", ".xls")):
        sheets_data = []
        openpyxl_mod = _get_openpyxl() if (file_path and os.path.exists(file_path)) else None
        if file_path and os.path.exists(file_path) and openpyxl_mod:
            try:
                wb = openpyxl_mod.load_workbook(file_path, data_only=False)
                for sheet_name in wb.sheetnames:
                    ws = wb[sheet_name]
                    s_rows: List[List[str]] = []
                    styles_map: Dict[str, Dict[str, Any]] = {}
                    for r_idx, row in enumerate(ws.iter_rows(values_only=False)):
                        r_vals = []
                        for c_idx, cell in enumerate(row):
                            val = cell.value
                            if val is None:
                                r_vals.append("")
                            elif isinstance(val, (datetime, date)):
                                r_vals.append(val.isoformat())
                            else:
                                r_vals.append(str(val))

                            # Capture cell styles cleanly
                            c_style: Dict[str, Any] = {}
                            try:
                                if cell.font:
                                    if cell.font.bold:
                                        c_style["b"] = 1
                                    if cell.font.italic:
                                        c_style["i"] = 1
                                    if cell.font.underline:
                                        c_style["u"] = 1
                                    fg = _xlsx_color_hex(cell.font.color)
                                    if fg:
                                        c_style["fg"] = fg
                                if cell.fill and getattr(cell.fill, "fill_type", None) == "solid":
                                    bg = _xlsx_color_hex(cell.fill.fgColor)
                                    if bg and bg.lower() != "#000000":
                                        c_style["bg"] = bg
                                if cell.alignment and cell.alignment.horizontal in ("left", "center", "right"):
                                    c_style["align"] = cell.alignment.horizontal
                            except Exception:
                                pass
                            if c_style:
                                styles_map[f"{r_idx},{c_idx}"] = c_style
                        s_rows.append(r_vals)

                    if not s_rows:
                        s_rows = [[""] * 10 for _ in range(20)]
                    max_cols = max(max((len(r) for r in s_rows), default=10), 10)
                    for r in s_rows:
                        if len(r) < max_cols:
                            r.extend([""] * (max_cols - len(r)))

                    merges: List[List[int]] = []
                    try:
                        for rng in ws.merged_cells.ranges:
                            merges.append([rng.min_row - 1, rng.min_col - 1, rng.max_row - 1, rng.max_col - 1])
                    except Exception:
                        pass

                    col_widths: Dict[str, int] = {}
                    try:
                        for col_letter, dim in ws.column_dimensions.items():
                            if dim and dim.width:
                                col_idx = openpyxl_mod.utils.column_index_from_string(col_letter) - 1
                                col_widths[str(col_idx)] = max(80, min(360, int(dim.width * 8)))
                    except Exception:
                        pass

                    freeze_rows = 0
                    try:
                        if ws.freeze_panes:
                            m_fp = re.match(r"^[A-Z]+(\d+)$", str(ws.freeze_panes).replace("$", ""))
                            if m_fp:
                                freeze_rows = max(0, int(m_fp.group(1)) - 1)
                    except Exception:
                        pass

                    sheets_data.append({
                        "name": sheet_name,
                        "rows_count": len(s_rows),
                        "cols_count": max_cols,
                        "data": s_rows,
                        "styles": styles_map,
                        "merges": merges,
                        "col_widths": col_widths,
                        "freeze_rows": freeze_rows,
                    })
            except Exception as e:
                logger.warning(f"Error reading XLSX {file_path}: {e}")

        is_ph = bool(storage_expected and not sheets_data)
        if not sheets_data:
            default_grid = [[""] * 10 for _ in range(20)]
            sheets_data = [{
                "name": "Sheet1",
                "rows_count": len(default_grid),
                "cols_count": 10,
                "data": default_grid,
                "styles": {},
                "merges": [],
                "col_widths": {},
                "freeze_rows": 0,
            }]

        return {
            "type": "spreadsheet",
            "file_type": "XLSX",
            "title": fallback_title,
            "sheets": sheets_data,
            "_is_placeholder": is_ph,
        }

    # 6. Documents (.docx, .doc, .rtf, .txt, .md) and default text/doc fallback
    content, is_ph = parse_docx_file_result(
        file_path,
        fallback_title,
        fallback_content,
        storage_expected=storage_expected and not bool(fallback_content),
    )
    return {
        "type": "document",
        "file_type": "TXT" if ("TXT" in ft or "MD" in ft or lower_path.endswith((".txt", ".md"))) else "DOCX",
        "title": fallback_title,
        "content": content,
        "_is_placeholder": is_ph,
    }


# ============================================================================
# MULTI-FORMAT SAVERS
# ============================================================================

def _html_to_docx_file(html: str, output_path: str, title: str = "Document"):
    """Compile rich HTML (headings, ordered/unordered lists, tables, formatting, and embedded images) into .docx."""
    docx_mod = _get_docx()
    if not docx_mod:
        clean_text = re.sub(r"<[^>]+>", "", html)
        with open(output_path, "w", encoding="utf-8") as f:
            f.write(clean_text)
        return

    _docx_shared = _get_docx_shared()
    doc = docx_mod.Document()
    norm_html = html.replace("&nbsp;", " ").replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
    block_splitter = re.compile(
        r"(<h[1-4][^>]*>.*?</h[1-4]>|<blockquote[^>]*>.*?</blockquote>|<table[^>]*>.*?</table>|<ol[^>]*>.*?</ol>|<ul[^>]*>.*?</ul>|<p[^>]*>.*?</p>|<div[^>]*>.*?</div>|<img\b[^>]*>)",
        re.DOTALL | re.IGNORECASE,
    )

    def _add_inline_or_images(paragraph, inner_html: str):
        img_parts = re.split(r'(<img\b[^>]*>)', inner_html, flags=re.IGNORECASE)
        for seg in img_parts:
            if not seg:
                continue
            if seg.lower().startswith("<img"):
                m_src = re.search(r'src=["\'](data:image/[^;]+;base64,([^"\']+))["\']', seg, re.IGNORECASE)
                if m_src:
                    try:
                        img_bytes = base64.b64decode(m_src.group(2))
                        run = paragraph.add_run()
                        if _docx_shared:
                            run.add_picture(io.BytesIO(img_bytes), width=_docx_shared.Inches(6.2))
                        else:
                            run.add_picture(io.BytesIO(img_bytes))
                    except Exception:
                        pass
            else:
                _add_formatted_runs_to_paragraph(paragraph, seg)

    def _append_blocks(html_chunk: str, depth: int = 0):
        if depth > 6 or not html_chunk:
            return
        parts = block_splitter.split(html_chunk)
        for block in parts:
            if not block or not block.strip():
                continue
            low = block.lstrip().lower()
            if low.startswith("<img"):
                p = doc.add_paragraph()
                _add_inline_or_images(p, block)
                continue

            if low.startswith("<table"):
                row_matches = re.findall(r"<tr[^>]*>(.*?)</tr>", block, re.DOTALL | re.IGNORECASE)
                if row_matches:
                    first_cells = re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", row_matches[0], re.DOTALL | re.IGNORECASE)
                    num_cols = max(len(first_cells), 1)
                    tbl = doc.add_table(rows=len(row_matches), cols=num_cols)
                    try:
                        tbl.style = "Table Grid"
                    except Exception:
                        pass
                    for r_idx, r_html in enumerate(row_matches):
                        cell_matches = re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", r_html, re.DOTALL | re.IGNORECASE)
                        for c_idx, c_html in enumerate(cell_matches):
                            if c_idx < num_cols:
                                tbl.cell(r_idx, c_idx).text = re.sub(r"<[^>]+>", "", c_html).strip()
                continue

            if low.startswith("<ol"):
                for li_html in re.findall(r"<li[^>]*>(.*?)</li>", block, re.DOTALL | re.IGNORECASE):
                    p = doc.add_paragraph(style="List Number")
                    _add_inline_or_images(p, li_html)
                continue

            if low.startswith("<ul"):
                for li_html in re.findall(r"<li[^>]*>(.*?)</li>", block, re.DOTALL | re.IGNORECASE):
                    p = doc.add_paragraph(style="List Bullet")
                    _add_inline_or_images(p, li_html)
                continue

            m_blk = re.match(r"^<(h[1-4]|p|div|blockquote)[^>]*>(.*)</\1>$", block.strip(), re.DOTALL | re.IGNORECASE)
            if not m_blk:
                raw_frag = re.sub(r"<[^>]+>", "", block).strip()
                if raw_frag or "<img" in low:
                    p = doc.add_paragraph()
                    _add_inline_or_images(p, block)
                continue

            tag = m_blk.group(1).lower()
            content = m_blk.group(2)
            if tag == "div" and re.search(r"<(h[1-4]|p|div|blockquote|table|ol|ul)\b", content, re.IGNORECASE):
                _append_blocks(content, depth + 1)
                continue

            raw_text = re.sub(r"<[^>]+>", "", content).strip()
            has_img = "<img" in content.lower()
            if not raw_text and not has_img:
                continue

            if tag == "h1":
                doc.add_heading(raw_text, level=1)
            elif tag == "h2":
                doc.add_heading(raw_text, level=2)
            elif tag == "h3":
                doc.add_heading(raw_text, level=3)
            elif tag == "h4":
                doc.add_heading(raw_text, level=4)
            elif tag == "blockquote":
                p = doc.add_paragraph(style="Intense Quote")
                _add_inline_or_images(p, content)
            else:
                p = doc.add_paragraph()
                _add_inline_or_images(p, content)

    _append_blocks(norm_html)
    doc.save(output_path)


def _add_formatted_runs_to_paragraph(paragraph, inner_html: str):
    """Tokenize HTML inline tags (<b>, <i>, <u>, <s>, <br>) and add formatted runs."""
    clean_br = re.sub(r"<br\s*/?>", "\n", inner_html, flags=re.IGNORECASE)
    tokens = re.split(
        r"(<b[^>]*>.*?</b>|<strong[^>]*>.*?</strong>|<i[^>]*>.*?</i>|<em[^>]*>.*?</em>|<u[^>]*>.*?</u>|<s[^>]*>.*?</s>)",
        clean_br,
        flags=re.DOTALL | re.IGNORECASE,
    )
    for tok in tokens:
        if not tok:
            continue
        is_bold = bool(re.match(r"<(b|strong)[^>]*>", tok, re.I))
        is_italic = bool(re.match(r"<(i|em)[^>]*>", tok, re.I))
        is_under = bool(re.match(r"<u[^>]*>", tok, re.I))
        is_strike = bool(re.match(r"<s[^>]*>", tok, re.I))
        text = re.sub(r"<[^>]+>", "", tok)
        if text:
            run = paragraph.add_run(text)
            if is_bold:
                run.bold = True
            if is_italic:
                run.italic = True
            if is_under:
                run.underline = True
            if is_strike:
                run.font.strike = True


def _slides_to_pptx_file(slides_list: List[Dict[str, Any]], output_path: str, title: str = "Presentation"):
    """Compile structured slides (title, subtitle, bullets, tables, embedded images, speaker notes) into a 16:9 .pptx file."""
    pptx_mod = _get_pptx()
    if not pptx_mod:
        with open(output_path, "w", encoding="utf-8") as f:
            f.write(json.dumps(slides_list, indent=2))
        return

    prs = pptx_mod.Presentation()
    prs.slide_width = pptx_mod.util.Inches(13.333)
    prs.slide_height = pptx_mod.util.Inches(7.5)

    for idx, s in enumerate(slides_list):
        has_extras = bool(s.get("images") or s.get("tables"))
        layout = 0 if (idx == 0 and not has_extras) else 1
        slide = prs.slides.add_slide(prs.slide_layouts[layout])
        if slide.shapes.title:
            slide.shapes.title.text = s.get("title") or f"Slide {idx + 1}"

        subtitle = s.get("subtitle") or ""
        bullets = s.get("bullets") or []
        body_text = s.get("content") or ""

        if layout == 0:
            if len(slide.placeholders) > 1:
                slide.placeholders[1].text = subtitle or body_text or "SHAMIIT Presentation"
        else:
            if len(slide.placeholders) > 1:
                tf = slide.placeholders[1].text_frame
                tf.clear()
                if bullets:
                    for b_idx, b in enumerate(bullets):
                        p = tf.paragraphs[0] if b_idx == 0 else tf.add_paragraph()
                        p.text = str(b)
                        p.level = 0
                elif body_text:
                    tf.paragraphs[0].text = body_text

        for img_idx, img_obj in enumerate((s.get("images") or [])[:4]):
            duri = img_obj if isinstance(img_obj, str) else (img_obj.get("data_uri") if isinstance(img_obj, dict) else "")
            if duri and "," in duri:
                try:
                    raw = base64.b64decode(duri.split(",", 1)[1])
                    left = pptx_mod.util.Inches(7.5 + (img_idx % 2) * 2.6)
                    top = pptx_mod.util.Inches(1.8 + (img_idx // 2) * 2.5)
                    slide.shapes.add_picture(io.BytesIO(raw), left, top, width=pptx_mod.util.Inches(2.4))
                except Exception:
                    pass

        for tbl_data in (s.get("tables") or [])[:2]:
            if tbl_data and tbl_data[0]:
                try:
                    rows_n = len(tbl_data)
                    cols_n = max(len(r) for r in tbl_data)
                    tbl_shape = slide.shapes.add_table(
                        rows_n, cols_n,
                        pptx_mod.util.Inches(0.8), pptx_mod.util.Inches(4.2),
                        pptx_mod.util.Inches(6.2), pptx_mod.util.Inches(2.2),
                    )
                    for r_i, row_vals in enumerate(tbl_data):
                        for c_i, val in enumerate(row_vals):
                            if c_i < cols_n:
                                tbl_shape.table.cell(r_i, c_i).text = str(val)
                except Exception:
                    pass

        notes = s.get("notes") or ""
        if notes and slide.has_notes_slide:
            slide.notes_slide.notes_text_frame.text = notes

    prs.save(output_path)


def save_sheets_to_disk(file_path: str, file_type: str, payload_data: Dict[str, Any], title: str = "Document") -> Tuple[int, str]:
    """Write updated sheet matrix (with styles/merges), presentation slides, or document content back to disk."""
    os.makedirs(os.path.dirname(file_path), exist_ok=True)
    ft = (file_type or "").upper()
    data_type = payload_data.get("type") or ""

    # 1. Plain Text / Markdown Save (.txt, .md, .log, .json)
    if "TXT" in ft or "MD" in ft or file_path.lower().endswith((".txt", ".md", ".log", ".json")):
        content = payload_data.get("content") or ""
        import html as html_lib
        plain_text = re.sub(r"</?(p|div|h[1-6]|li|blockquote)[^>]*>", "\n", content, flags=re.IGNORECASE)
        plain_text = re.sub(r"<br\s*/?>", "\n", plain_text, flags=re.IGNORECASE)
        plain_text = re.sub(r"<[^>]+>", "", plain_text)
        plain_text = html_lib.unescape(plain_text).strip()
        with open(file_path, "w", encoding="utf-8") as f:
            f.write(plain_text)

    # 2. Presentation Save (.pptx)
    elif data_type == "presentation" or "PPT" in ft or file_path.lower().endswith((".pptx", ".ppt")):
        slides = payload_data.get("slides") or []
        _slides_to_pptx_file(slides, file_path, title)

    # 3. Document Save (.docx, .doc, .rtf)
    elif data_type == "document" or "DOC" in ft or file_path.lower().endswith((".docx", ".doc", ".rtf")):
        content = payload_data.get("content") or "<p></p>"
        _html_to_docx_file(content, file_path, title)

    # 4. CSV / TSV Save
    elif "CSV" in ft or "TSV" in ft or file_path.lower().endswith((".csv", ".tsv")):
        sheets = payload_data.get("sheets") or []
        first_sheet_data = sheets[0].get("data") if sheets else []
        with open(file_path, "w", encoding="utf-8", newline="") as f:
            writer = SafeCsvWriter(f)
            for row in first_sheet_data:
                writer.writerow(row)

    # 5. XLSX Save (with bold/italic/color/fill/alignment/merges preserved)
    elif ("XLS" in ft or file_path.lower().endswith(".xlsx")):
        openpyxl_mod = _get_openpyxl()
        if not openpyxl_mod:
            raise RuntimeError("openpyxl not available")
        wb = openpyxl_mod.Workbook()
        default_sheet = wb.active
        sheets = payload_data.get("sheets") or []
        for idx, s in enumerate(sheets):
            s_name = s.get("name") or f"Sheet{idx+1}"
            ws = wb.create_sheet(title=s_name[:31])
            for r in s.get("data", []):
                ws.append(r)
            s_styles = s.get("styles") or {}
            if isinstance(s_styles, dict):
                for key, st in s_styles.items():
                    try:
                        r_i, c_i = [int(x) for x in key.split(",")]
                        cell = ws.cell(row=r_i + 1, column=c_i + 1)
                        fg_hex = str(st.get("fg") or "").lstrip("#")
                        if st.get("b") or st.get("i") or st.get("u") or (len(fg_hex) == 6):
                            cell.font = openpyxl_mod.styles.Font(
                                bold=bool(st.get("b")),
                                italic=bool(st.get("i")),
                                underline="single" if st.get("u") else None,
                                color=fg_hex if len(fg_hex) == 6 else None,
                            )
                        bg_hex = str(st.get("bg") or "").lstrip("#")
                        if len(bg_hex) == 6:
                            cell.fill = openpyxl_mod.styles.PatternFill(start_color=bg_hex, end_color=bg_hex, fill_type="solid")
                        if st.get("align") in ("left", "center", "right"):
                            cell.alignment = openpyxl_mod.styles.Alignment(horizontal=st["align"])
                    except Exception:
                        continue
            for m in (s.get("merges") or []):
                try:
                    ws.merge_cells(start_row=m[0] + 1, start_column=m[1] + 1, end_row=m[2] + 1, end_column=m[3] + 1)
                except Exception:
                    continue
        if default_sheet and len(wb.sheetnames) > 1:
            wb.remove(default_sheet)
        wb.save(file_path)

    # 6. Fallback
    else:
        content = payload_data.get("content") or ""
        with open(file_path, "w", encoding="utf-8") as f:
            f.write(content)

    file_size = os.path.getsize(file_path)
    with open(file_path, "rb") as f:
        checksum = hashlib.sha256(f.read()).hexdigest()

    return file_size, checksum


# Backward compatibility alias
save_document_data = save_sheets_to_disk


# ============================================================================
# REAL-TIME COLLABORATIVE ROOM & HUB (REDIS PUB/SUB MULTI-WORKER ENABLED)
# ============================================================================

LOCAL_WORKER_ID = str(uuid.uuid4())[:8]


class DocumentCollabRoom:
    """In-memory & Redis PubSub collaboration room supporting cross-worker synchronization across all formats."""
    def __init__(self, doc_id: str, institute_id: str, doc_metadata: dict, initial_data: dict, file_path: Optional[str]):
        self.doc_id = doc_id
        self.institute_id = institute_id
        self.doc_metadata = doc_metadata
        self.data = initial_data
        self.file_path = file_path
        self.version = 1
        self.users: Dict[str, dict] = {} # conn_id -> user_dict
        self.connections: Dict[str, WebSocket] = {} # conn_id -> ws
        self.events_history: List[dict] = []
        self.dirty = False
        self.last_saved_at = datetime.utcnow()
        self.last_activity_ts = time.time()
        self._last_redis_state_ts = 0.0
        self.color_idx = 0
        self._sub_task = None

    def start_redis_listener(self):
        if not self._sub_task or self._sub_task.done():
            self._sub_task = asyncio.create_task(self._redis_subscribe_loop())

    async def _redis_subscribe_loop(self):
        rc = None
        pubsub = None
        try:
            from app.cache.redis_client import get_pubsub_redis
            rc = get_pubsub_redis()
            if not rc:
                return
            pubsub = rc.pubsub(ignore_subscribe_messages=True)
            await pubsub.subscribe(f"collab:channel:{self.doc_id}")
            async for item in pubsub.listen():
                if item.get("type") == "message":
                    try:
                        raw = item.get("data")
                        if not raw:
                            continue
                        msg = json.loads(raw)
                        if msg.get("_worker_id") == LOCAL_WORKER_ID:
                            continue  # Ignore self-published messages

                        mtype = msg.get("type")
                        if mtype == "version_restored":
                            self.dirty = False
                            collab_hub.rooms.pop(self.doc_id, None)
                        elif mtype == "content_updated" and msg.get("content") is not None:
                            self.data["content"] = msg["content"]
                        elif mtype == "presentation_updated" and msg.get("slides") is not None:
                            self.data["slides"] = msg["slides"]
                        elif mtype == "cell_updated":
                            sheet = msg.get("sheet", 0)
                            row = msg.get("row", 0)
                            col = msg.get("col", 0)
                            val = msg.get("value", "")
                            sheets = self.data.get("sheets") or []
                            if sheet < len(sheets):
                                grid = sheets[sheet].get("data") or []
                                while len(grid) <= row: grid.append([])
                                while len(grid[row]) <= col: grid[row].append("")
                                grid[row][col] = val

                        # Broadcast to all local WebSockets on this worker
                        dead_conns = []
                        for cid, ws in list(self.connections.items()):
                            try:
                                await ws.send_json(msg)
                            except Exception:
                                dead_conns.append(cid)
                        for cid in dead_conns:
                            self.connections.pop(cid, None)
                            self.users.pop(cid, None)
                    except Exception as err:
                        logger.warning(f"Error handling Redis collab message: {err}")
        except asyncio.CancelledError:
            raise
        except Exception as e:
            logger.warning(f"Redis collab listener stopped: {e}")
        finally:
            try:
                if pubsub is not None:
                    await pubsub.aclose()
            except Exception:
                pass
            try:
                if rc is not None:
                    await rc.aclose()
            except Exception:
                pass

    def get_next_color(self) -> str:
        color = COLLAB_COLORS[self.color_idx % len(COLLAB_COLORS)]
        self.color_idx += 1
        return color

    async def add_connection(self, conn_id: str, user_dict: dict, ws: Optional[WebSocket] = None):
        user_info = {
            "conn_id": conn_id,
            "id": user_dict.get("id") or conn_id,
            "name": user_dict.get("full_name") or user_dict.get("name") or "Collaborator",
            "role": user_dict.get("role") or "User",
            "color": self.get_next_color(),
            "cursor": None,
            "joined_at": datetime.now(timezone.utc).isoformat()
        }
        self.users[conn_id] = user_info
        if ws:
            self.connections[conn_id] = ws

        self.start_redis_listener()

        # Update Redis user registry
        all_users = list(self.users.values())
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc:
                await rc.hset(f"collab:users:{self.doc_id}", conn_id, json.dumps(user_info, default=str))
                await rc.expire(f"collab:users:{self.doc_id}", 3600)
                raw_users = await rc.hgetall(f"collab:users:{self.doc_id}")
                if raw_users:
                    all_users = [json.loads(v) for v in raw_users.values()]
        except Exception:
            pass

        event = {
            "type": "user_joined",
            "user": user_info,
            "total_users": len(all_users),
            "users": all_users
        }
        await self.broadcast(event, exclude_conn_id=conn_id)
        return user_info

    async def remove_connection(self, conn_id: str):
        user_info = self.users.pop(conn_id, None)
        self.connections.pop(conn_id, None)

        all_users = list(self.users.values())
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc:
                await rc.hdel(f"collab:users:{self.doc_id}", conn_id)
                raw_users = await rc.hgetall(f"collab:users:{self.doc_id}")
                if raw_users:
                    all_users = [json.loads(v) for v in raw_users.values()]
        except Exception:
            pass

        if user_info:
            event = {
                "type": "user_left",
                "conn_id": conn_id,
                "user": user_info,
                "total_users": len(all_users),
                "users": all_users
            }
            await self.broadcast(event)

        self.last_activity_ts = time.time()
        if not self.connections:
            self.events_history.clear()
            if self._sub_task and not self._sub_task.done():
                self._sub_task.cancel()
            collab_hub.evict_idle_rooms()

    async def broadcast(self, message: dict, exclude_conn_id: Optional[str] = None):
        now = time.time()
        self.last_activity_ts = now
        message["_version"] = self.version
        message["_ts"] = now
        message["_worker_id"] = LOCAL_WORKER_ID
        self.events_history.append(message)
        if len(self.events_history) > 100:
            self.events_history.pop(0)

        # 1. Send locally to this worker's connections
        dead_conns = []
        for cid, ws in list(self.connections.items()):
            if cid == exclude_conn_id:
                continue
            try:
                await ws.send_json(message)
            except Exception:
                dead_conns.append(cid)

        for cid in dead_conns:
            self.connections.pop(cid, None)
            self.users.pop(cid, None)

        # 2. Publish to Redis so all other Gunicorn workers broadcast to their connections
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc:
                await rc.publish(f"collab:channel:{self.doc_id}", json.dumps(message, default=str))
                mtype = message.get("type")
                if mtype in ("content_updated", "presentation_updated", "cell_updated", "saved"):
                    should_sync_state = (mtype == "saved") or (
                        (now - self._last_redis_state_ts) >= _COLLAB_REDIS_DEBOUNCE_SECONDS
                    )
                    if should_sync_state:
                        encoded_state = _encode_collab_redis_state(self.data)
                        self._last_redis_state_ts = now
                        if encoded_state is not None:
                            await rc.setex(f"collab:state:{self.doc_id}", 7200, encoded_state)
        except Exception as e:
            logger.warning(f"Redis broadcast publish failed: {e}")

    # ─── Spreadsheet Actions ───
    def apply_cell_edit(self, sheet_idx: int, row: int, col: int, value: str, user_dict: dict) -> dict:
        sheets = self.data.get("sheets") or []
        if sheet_idx >= len(sheets):
            return {"error": "Sheet index out of range"}
        sheet = sheets[sheet_idx]
        grid = sheet.get("data") or []

        while len(grid) <= row:
            grid.append([""] * (sheet.get("cols_count") or 10))
        while len(grid[row]) <= col:
            grid[row].append("")

        old_val = grid[row][col]
        grid[row][col] = str(value)
        sheet["rows_count"] = len(grid)
        sheet["cols_count"] = max(len(r) for r in grid)

        self.version += 1
        self.dirty = True

        event = {
            "type": "cell_updated",
            "sheet": sheet_idx,
            "row": row,
            "col": col,
            "value": str(value),
            "old_value": old_val,
            "author_id": user_dict.get("id"),
            "author_name": user_dict.get("full_name") or user_dict.get("name") or "User",
            "version": self.version
        }
        return event

    def apply_structure_change(self, change_type: str, sheet_idx: int, params: dict, user_dict: dict) -> dict:
        sheets = self.data.get("sheets") or []
        if sheet_idx >= len(sheets):
            return {"error": "Sheet index out of range"}
        sheet = sheets[sheet_idx]
        grid = sheet.get("data") or []
        cols_count = sheet.get("cols_count") or 10

        if change_type == "add_row":
            after_row = params.get("row", len(grid))
            new_row = [""] * cols_count
            grid.insert(after_row, new_row)
            sheet["rows_count"] = len(grid)
        elif change_type == "delete_row":
            del_row = params.get("row", len(grid) - 1)
            if 0 <= del_row < len(grid) and len(grid) > 1:
                grid.pop(del_row)
                sheet["rows_count"] = len(grid)
        elif change_type == "add_col":
            for r in grid:
                r.append("")
            sheet["cols_count"] = len(grid[0]) if grid else 10

        self.version += 1
        self.dirty = True
        return {
            "type": "structure_updated",
            "change_type": change_type,
            "sheet": sheet_idx,
            "rows_count": sheet["rows_count"],
            "cols_count": sheet["cols_count"],
            "data": grid,
            "version": self.version
        }

    # ─── Word / Document Actions ───
    def apply_content_edit(self, content: str, user_dict: dict) -> dict:
        self.data["content"] = str(content)
        self.version += 1
        self.dirty = True
        event = {
            "type": "content_updated",
            "content": str(content),
            "author_id": user_dict.get("id"),
            "author_name": user_dict.get("full_name") or user_dict.get("name") or "User",
            "version": self.version
        }
        return event

    # ─── Presentation Actions ───
    def apply_presentation_edit(self, action: str, params: dict, user_dict: dict) -> dict:
        slides = self.data.get("slides") or []
        if "slides" in params and isinstance(params["slides"], list):
            slides = params["slides"]
        elif action == "update_slide":
            slide_idx = int(params.get("slide_idx", 0))
            if 0 <= slide_idx < len(slides):
                if "title" in params:
                    slides[slide_idx]["title"] = str(params["title"])
                if "subtitle" in params:
                    slides[slide_idx]["subtitle"] = str(params["subtitle"])
                if "bullets" in params:
                    slides[slide_idx]["bullets"] = list(params["bullets"])
                if "notes" in params:
                    slides[slide_idx]["notes"] = str(params["notes"])
        elif action == "add_slide":
            new_id = len(slides) + 1
            slides.append({
                "id": new_id,
                "title": params.get("title") or f"Slide {new_id}",
                "subtitle": params.get("subtitle") or "",
                "bullets": params.get("bullets") or ["New discussion topic", "Key takeaway"],
                "notes": params.get("notes") or "",
                "layout": "bullets"
            })
        elif action == "delete_slide":
            slide_idx = int(params.get("slide_idx", -1))
            if 0 <= slide_idx < len(slides) and len(slides) > 1:
                slides.pop(slide_idx)
                for i, s in enumerate(slides):
                    s["id"] = i + 1

        self.data["slides"] = slides
        self.version += 1
        self.dirty = True

        event = {
            "type": "presentation_updated",
            "action": action,
            "slides": slides,
            "active_slide": params.get("active_slide", 0),
            "author_id": user_dict.get("id"),
            "author_name": user_dict.get("full_name") or user_dict.get("name") or "User",
            "version": self.version
        }
        return event


class DocumentCollabHub:
    """Global manager for all live collaborative rooms."""
    def __init__(self):
        self.rooms: Dict[str, DocumentCollabRoom] = {}
        self.lock = asyncio.Lock()

    async def invalidate_room(self, doc_id: str, restored_version: Optional[int] = None) -> None:
        """Drop any cached in-memory or Redis state across all workers after file/version/metadata updates."""
        local_room = None
        async with self.lock:
            local_room = self.rooms.pop(doc_id, None)
            if local_room:
                local_room.dirty = False
                if local_room._sub_task and not local_room._sub_task.done():
                    local_room._sub_task.cancel()
        if local_room and local_room.connections:
            restore_msg = {"type": "version_restored", "version_number": restored_version}
            for ws in list(local_room.connections.values()):
                try:
                    await ws.send_json(restore_msg)
                except Exception:
                    pass
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc:
                await rc.delete(f"collab:state:{doc_id}")
                await rc.publish(
                    f"collab:channel:{doc_id}",
                    json.dumps({"_worker_id": LOCAL_WORKER_ID, "type": "version_restored", "version_number": restored_version}),
                )
        except Exception:
            pass

    @staticmethod
    def _is_valid_cached_state(state_dict: Any, expected_doc_type: str) -> bool:
        if not isinstance(state_dict, dict) or not state_dict:
            return False
        if state_dict.get("_is_placeholder"):
            return False
        content = str(state_dict.get("content") or "")
        if "PK\x03\x04" in content or "word/numbering.xml" in content or ("\ufffd" * 3) in content:
            return False
        if "This document is ready for real-time collaborative editing by authorized institute members." in content:
            return False
        cached_type = str(state_dict.get("type") or "")
        if expected_doc_type and cached_type and cached_type != expected_doc_type:
            return False
        return True

    def evict_idle_rooms(self, max_idle_seconds: float = _COLLAB_IDLE_EVICT_SECONDS) -> int:
        now = time.time()
        evicted = 0
        for rid, room in list(self.rooms.items()):
            if room.connections:
                continue
            if (now - getattr(room, "last_activity_ts", now)) >= max_idle_seconds:
                if room._sub_task and not room._sub_task.done():
                    room._sub_task.cancel()
                room.events_history.clear()
                room.data = {}
                self.rooms.pop(rid, None)
                evicted += 1
        return evicted

    async def get_or_create_room(self, doc_id: str, institute_id: str, doc_metadata: dict) -> DocumentCollabRoom:
        self.evict_idle_rooms()
        async with self.lock:
            expected_storage_path = doc_metadata.get("storage_path")
            expected_version = doc_metadata.get("version_number")
            if doc_id in self.rooms:
                existing = self.rooms[doc_id]
                same_storage = existing.doc_metadata.get("_loaded_storage_path") == expected_storage_path
                same_version = existing.doc_metadata.get("version_number") == expected_version
                if not existing.data.get("_is_placeholder") and same_storage and same_version:
                    existing.doc_metadata.update(doc_metadata)
                    return existing
                if existing._sub_task and not existing._sub_task.done():
                    existing._sub_task.cancel()
                self.rooms.pop(doc_id, None)

            file_path = await ensure_local_document_file(doc_metadata)
            file_type = doc_metadata.get("file_type") or "DOCX"
            title = doc_metadata.get("title") or doc_metadata.get("file_name") or "Document"
            storage_expected = bool(
                expected_storage_path
                or (doc_metadata.get("file_url") and not str(doc_metadata.get("file_url")).rstrip("/").endswith("/download"))
            )
            initial_data = parse_file_to_sheets(
                file_path,
                file_type,
                doc_metadata.get("content"),
                fallback_title=title,
                storage_expected=storage_expected,
            )
            expected_doc_type = str(initial_data.get("type") or "")

            # Check if Redis has live state from another worker (never use poisoned/placeholder cache)
            try:
                from app.cache.redis_client import get_redis
                rc = get_redis()
                if rc:
                    cached_state = await rc.get(f"collab:state:{doc_id}")
                    if cached_state:
                        state_dict = _decode_collab_redis_state(cached_state)
                        if self._is_valid_cached_state(state_dict, expected_doc_type):
                            initial_data = state_dict
                        else:
                            await rc.delete(f"collab:state:{doc_id}")
            except Exception:
                pass

            meta_copy = dict(doc_metadata)
            meta_copy["_loaded_storage_path"] = expected_storage_path
            room = DocumentCollabRoom(
                doc_id=doc_id,
                institute_id=institute_id,
                doc_metadata=meta_copy,
                initial_data=initial_data,
                file_path=file_path
            )
            self.rooms[doc_id] = room
            return room

    def get_room(self, doc_id: str) -> Optional[DocumentCollabRoom]:
        return self.rooms.get(doc_id)


# Global Hub Singleton
collab_hub = DocumentCollabHub()


# ============================================================================
# HTML TEMPLATE RENDERERS
# ============================================================================

def render_access_denied_html(title: str, reason: str, error_code: int = 403) -> str:
    """Render an authoritative branded Access Denied / Unauthorized page."""
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>{title} • SHAMIIT Security</title>
  <style>
    body {{
      background: #0B132B;
      color: #E2E8F0;
      font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;
      display: flex;
      align-items: center;
      justify-content: center;
      min-height: 100vh;
      margin: 0;
      padding: 20px;
      box-sizing: border-box;
    }}
    .card {{
      background: #1C2541;
      border: 1px solid rgba(239, 68, 68, 0.35);
      border-radius: 18px;
      max-width: 520px;
      width: 100%;
      padding: 40px 36px;
      text-align: center;
      box-shadow: 0 24px 48px rgba(0,0,0,0.5);
    }}
    .icon {{
      width: 72px;
      height: 72px;
      margin: 0 auto 24px;
      background: rgba(239, 68, 68, 0.15);
      border: 1px solid rgba(239, 68, 68, 0.4);
      border-radius: 50%;
      display: flex;
      align-items: center;
      justify-content: center;
      font-size: 32px;
    }}
    h1 {{
      font-size: 22px;
      font-weight: 800;
      color: #F87171;
      margin: 0 0 14px;
    }}
    p {{
      color: #94A3B8;
      font-size: 14.5px;
      line-height: 1.65;
      margin: 0 0 28px;
    }}
    .btn {{
      display: inline-block;
      background: #2563EB;
      color: #FFFFFF;
      text-decoration: none;
      font-size: 14px;
      font-weight: 700;
      padding: 12px 28px;
      border-radius: 10px;
      transition: background 0.2s, transform 0.1s;
    }}
    .btn:hover {{
      background: #1D4ED8;
      transform: translateY(-1px);
    }}
    .security-note {{
      margin-top: 24px;
      font-size: 11.5px;
      color: #64748B;
    }}
  </style>
</head>
<body>
  <div class="card">
    <div class="icon">🔒</div>
    <h1>{title}</h1>
    <p>{reason}</p>
    <a href="javascript:if(window.history.length>1){{history.back();}}else{{window.location.href='/';}}" class="btn">Go Back</a>
    <div class="security-note">SHAMIIT Unified Security &amp; Access Control Protocol</div>
  </div>
</body>
</html>"""

from .collab_editor_views import (
    render_collaborative_editor_html,
    render_collaborative_document_html,
    render_collaborative_presentation_html,
    render_collaborative_image_html,
    render_collaborative_pdf_html,
    render_collaborative_spreadsheet_html,
)
