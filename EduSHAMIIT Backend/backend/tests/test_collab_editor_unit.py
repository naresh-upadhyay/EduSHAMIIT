"""
Offline unit tests for collaborative document parsing, binary guards, storage hydration,
and format-specific authenticated HTML viewers (EduSHAMIIT).
"""

import os
import zipfile
from unittest.mock import patch

import pytest

os.environ.setdefault("TESTING", "1")

from app.api import collab_editor


def _build_minimal_docx(path: str, heading: str, body: str, with_image: bool = False) -> None:
    """Create a valid OOXML .docx archive containing text, table, and optional PNG."""
    img_rels = ""
    drawing_xml = ""
    if with_image:
        img_rels = (
            '<Relationship Id="rId1" '
            'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
            'Target="media/image1.png"/>'
        )
        drawing_xml = (
            '<w:p><w:r><w:drawing>'
            '<a:blip xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
            'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:embed="rId1"/>'
            '</w:drawing></w:r></w:p>'
        )

    doc_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        "<w:body>"
        f'<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>{heading}</w:t></w:r></w:p>'
        f"<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>{body}</w:t></w:r></w:p>"
        f"{drawing_xml}"
        "<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Cell-Alpha</w:t></w:r></w:p></w:tc>"
        "<w:tc><w:p><w:r><w:t>Cell-Beta</w:t></w:r></w:p></w:tc></w:tr></w:tbl>"
        "</w:body></w:document>"
    )
    rels_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        f"{img_rels}"
        "</Relationships>"
    )
    content_types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="png" ContentType="image/png"/>'
        "</Types>"
    )
    tiny_png = (
        b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
        b"\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc\xf8\xcf\xc0\x00\x00"
        b"\x03\x01\x01\x00\x18\xdd\x8d\xb0\x00\x00\x00\x00IEND\xaeB`\x82"
    )
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("[Content_Types].xml", content_types)
        zf.writestr("_rels/.rels", '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>')
        zf.writestr("word/document.xml", doc_xml)
        zf.writestr("word/_rels/document.xml.rels", rels_xml)
        if with_image:
            zf.writestr("word/media/image1.png", tiny_png)


def test_parse_docx_without_python_docx_never_dumps_zip_garbage(tmp_path):
    doc_path = str(tmp_path / "sample.docx")
    _build_minimal_docx(doc_path, "Testing document", "Actual uploaded paragraph content", with_image=True)

    with patch.object(collab_editor, "docx", None):
        html, is_ph = collab_editor.parse_docx_file_result(doc_path, "Testing document")

    assert is_ph is False
    assert "PK\x03\x04" not in html
    assert "word/numbering.xml" not in html
    assert "<h1>Testing document</h1>" in html
    assert "<b>Actual uploaded paragraph content</b>" in html
    assert "Cell-Alpha" in html and "Cell-Beta" in html
    assert "data:image/png;base64," in html


def test_binary_guard_blocks_raw_binary_decoding(tmp_path):
    bin_path = str(tmp_path / "corrupt.bin")
    with open(bin_path, "wb") as f:
        f.write(b"PK\x03\x04\x14\x00\x00\x00word/numbering.xml\x00\xff\xfe\xfd" + b"\x00" * 32)

    html, is_ph = collab_editor.parse_docx_file_result(bin_path, "Corrupt Doc")
    assert is_ph is True
    assert "PK\x03\x04" not in html
    assert "word/numbering.xml" not in html


@pytest.mark.anyio
async def test_ensure_local_document_file_hydrates_from_supabase_storage(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("SUPABASE_URL", "https://example.supabase.co")
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", "test-service-key")
    src_docx = str(tmp_path / "source.docx")
    _build_minimal_docx(src_docx, "Hydrated Title", "Bytes recovered from Supabase Storage")
    real_bytes = open(src_docx, "rb").read()

    doc_meta = {
        "id": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
        "institute_id": "11111111-1111-1111-1111-111111111111",
        "owner_id": "22222222-2222-2222-2222-222222222222",
        "storage_path": "assets/documents/11111111-1111-1111-1111-111111111111/aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee.docx",
        "file_url": "https://example.supabase.co/storage/v1/object/public/documents/11111111-1111-1111-1111-111111111111/doc.docx",
        "file_name": "Untitled document.docx",
        "file_type": "DOCX",
    }

    class _Resp:
        def __init__(self, status_code, content):
            self.status_code = status_code
            self.content = content

    class _Client:
        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def get(self, url, headers=None):
            return _Resp(200, real_bytes)

    with patch("httpx.AsyncClient", return_value=_Client()):
        local_path = await collab_editor.ensure_local_document_file(doc_meta)

    assert local_path and os.path.exists(local_path)
    html, is_ph = collab_editor.parse_docx_file_result(local_path, "My Real Title")
    assert is_ph is False
    assert "Bytes recovered from Supabase Storage" in html


def test_editor_html_uses_real_doc_title_and_appends_token_to_assets():
    doc = {
        "id": "785ec212-e95a-4a15-93e0-f0dd805a6aa6",
        "institute_id": "11111111-1111-1111-1111-111111111111",
        "title": "Shared testing document",
        "file_name": "Untitled document.docx",
        "file_type": "DOCX",
        "version_number": 1,
    }
    html = collab_editor.render_collaborative_document_html(
        doc=doc,
        initial_data={"type": "document", "content": "<p>Real body text</p>"},
        current_user={"id": "u1", "full_name": "Tester"},
        token="tok+123",
        can_edit=True,
    )
    assert '<span class="doc-title" id="doc-title" title="Untitled document.docx">Shared testing document</span>' in html
    assert "/download${AUTH_QS}" in html
    assert "/collab/poll${AUTH_QS}" in html
    assert "display: block;" in html
    assert "background: #FFFFFF !important;" in html
    assert "toggleSideDrawer('comments')" in html
    assert "openShareModal()" in html


def test_rich_docx_headers_footers_footnotes_ol_textbox_and_non_clipping_viewport(tmp_path):
    doc_path = str(tmp_path / "rich_spec.docx")
    content_types = '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"></Types>'
    rels = (
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rIdH1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>'
        '<Relationship Id="rIdF1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>'
        '<Relationship Id="rIdN1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>'
        '<Relationship Id="rIdFN1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes" Target="footnotes.xml"/>'
        '</Relationships>'
    )
    numbering_xml = (
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:abstractNum w:abstractNumId="1"><w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>'
        '<w:num w:numId="7"><w:abstractNumId w:val="1"/></w:num>'
        '</w:numbering>'
    )
    header_xml = '<?xml version="1.0" encoding="UTF-8"?><w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:r><w:t>CONFIDENTIAL HEADER</w:t></w:r></w:p></w:hdr>'
    footer_xml = '<?xml version="1.0" encoding="UTF-8"?><w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:r><w:t>PAGE FOOTER NOTICE</w:t></w:r></w:p></w:ftr>'
    footnotes_xml = '<?xml version="1.0" encoding="UTF-8"?><w:footnotes xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:footnote w:id="1"><w:p><w:r><w:t>Footnote verification text</w:t></w:r></w:p></w:footnote></w:footnotes>'
    document_xml = (
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:body>'
        '<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="7"/></w:numPr></w:pPr><w:r><w:t>First ordered step</w:t></w:r></w:p>'
        '<w:p><w:r><w:pict><v:shape xmlns:v="urn:schemas-microsoft-com:vml"><w:txbxContent><w:p><w:r><w:t>TextBox Callout</w:t></w:r></w:p></w:txbxContent></v:shape></w:pict></w:r></w:p>'
        '</w:body></w:document>'
    )
    with zipfile.ZipFile(doc_path, "w") as zf:
        zf.writestr("[Content_Types].xml", content_types)
        zf.writestr("word/_rels/document.xml.rels", rels)
        zf.writestr("word/numbering.xml", numbering_xml)
        zf.writestr("word/header1.xml", header_xml)
        zf.writestr("word/footer1.xml", footer_xml)
        zf.writestr("word/footnotes.xml", footnotes_xml)
        zf.writestr("word/document.xml", document_xml)

    parsed_html, is_ph = collab_editor.parse_docx_file_result(doc_path, "Rich Spec")
    assert is_ph is False
    assert "CONFIDENTIAL HEADER" in parsed_html
    assert "PAGE FOOTER NOTICE" in parsed_html
    assert "Footnote verification text" in parsed_html
    assert "<ol" in parsed_html and "First ordered step" in parsed_html
    assert "TextBox Callout" in parsed_html


def test_rich_pptx_images_tables_and_xlsx_styles(tmp_path):
    pptx_path = str(tmp_path / "rich_deck.pptx")
    png_b64 = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc\xf8\xcf\xc0\x00\x00\x03\x01\x01\x00\x18\xdd\x8d\xb0\x00\x00\x00\x00IEND\xaeB`\x82"
    slide_xml = (
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<p:cSld><p:spTree>'
        '<p:sp><p:txBody><a:p><a:r><a:t>Visual Slide</a:t></a:r></a:p></p:txBody></p:sp>'
        '<p:pic><p:blipFill><a:blip r:embed="rIdImg1"/></p:blipFill></p:pic>'
        '<p:graphicFrame><a:graphic><a:graphicData><a:tbl>'
        '<a:tr><a:tc><a:txBody><a:p><a:r><a:t>ColA</a:t></a:r></a:p></a:txBody></a:tc></a:tr>'
        '</a:tbl></a:graphicData></a:graphic></p:graphicFrame>'
        '</p:spTree></p:cSld></p:sld>'
    )
    slide_rels = (
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rIdImg1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>'
        '</Relationships>'
    )
    with zipfile.ZipFile(pptx_path, "w") as zf:
        zf.writestr("ppt/slides/slide1.xml", slide_xml)
        zf.writestr("ppt/slides/_rels/slide1.xml.rels", slide_rels)
        zf.writestr("ppt/media/image1.png", png_b64)

    slides, is_ph = collab_editor.parse_pptx_file_result(pptx_path, "Deck")
    assert is_ph is False
    assert slides[0]["images"] and slides[0]["images"][0]["data_uri"].startswith("data:image/png;base64,")
    assert slides[0]["tables"] == [[["ColA"]]]

    import openpyxl
    from openpyxl.styles import Font
    xlsx_path = str(tmp_path / "rich_sheet.xlsx")
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Budget"
    ws["A1"] = "Revenue"
    ws["A1"].font = Font(bold=True, color="FF2563EB")
    ws["B1"] = 1500
    wb.save(xlsx_path)

    parsed = collab_editor.parse_file_to_sheets(xlsx_path, "XLSX")
    sheets = parsed["sheets"]
    assert sheets[0]["name"] == "Budget"
    assert sheets[0]["styles"]["0,0"]["b"] == 1
    assert sheets[0]["styles"]["0,0"]["fg"] == "#2563EB"


def test_collab_redis_compression_cap_and_idle_room_eviction():
    import time as _t
    sample = {"type": "document", "content": "<p>" + ("Hello EduSHAMIIT " * 1000) + "</p>"}
    encoded = collab_editor._encode_collab_redis_state(sample)
    assert encoded is not None and encoded.startswith("ZLIB1:")
    assert len(encoded) < len("<p>" + ("Hello EduSHAMIIT " * 1000) + "</p>")
    decoded = collab_editor._decode_collab_redis_state(encoded)
    assert decoded == sample

    assert collab_editor._decode_collab_redis_state('{"type":"document","content":"ok"}') == {
        "type": "document",
        "content": "ok",
    }

    import os as _os
    import base64 as _b64
    huge_payload = {"type": "document", "content": _b64.b64encode(_os.urandom(4_500_000)).decode("ascii")}
    assert collab_editor._encode_collab_redis_state(huge_payload) is None

    hub = collab_editor.DocumentCollabHub()
    room = collab_editor.DocumentCollabRoom("doc-evict-edu-1", "inst-1", {}, {"content": "big"}, None)
    room.last_activity_ts = _t.time() - 600
    hub.rooms["doc-evict-edu-1"] = room
    assert hub.evict_idle_rooms(max_idle_seconds=300) == 1
    assert "doc-evict-edu-1" not in hub.rooms

