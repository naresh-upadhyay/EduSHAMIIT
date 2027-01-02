"""
Shared Bulk Spreadsheet & Tabular Data Engine for EduSHAMIIT ERP.
Provides unified CSV & Excel (.xlsx) template generation, data export,
and resilient parsing/validation across all enterprise modules.
"""
import csv
import io
import re
from datetime import date, datetime
from typing import Any, Dict, List, Optional, Sequence, Tuple


def _openpyxl_symbols():
    """Lazy-load openpyxl only when generating or parsing Excel workbooks."""
    from openpyxl import Workbook, load_workbook
    from openpyxl.styles import Alignment, Font, PatternFill
    from openpyxl.utils import get_column_letter
    return Workbook, load_workbook, Alignment, Font, PatternFill, get_column_letter


MAX_UPLOAD_BYTES = 10 * 1024 * 1024  # 10 MB safety limit
MAX_UPLOAD_ROWS = 5000


def sanitize_spreadsheet_cell(val: Any) -> Any:
    """Neutralize CSV/Excel formula injection (=, +, -, @, tab, cr) for string cells."""
    if val is None:
        return ""
    if isinstance(val, (int, float)):
        return val
    s = str(val)
    if not s:
        return ""
    # Allow negative numbers like -123.45 without escaping
    if s[0] == "-" and len(s) > 1 and (s[1].isdigit() or s[1] == "."):
        try:
            float(s)
            return s
        except ValueError:
            pass
    if s[0] in ("=", "+", "-", "@", "\t", "\r"):
        return "'" + s
    return s


def normalize_header(h: Any) -> str:
    """Normalize a column header into a canonical snake_case key."""
    if h is None:
        return ""
    s = str(h).strip()
    # Strip trailing hints like "(Optional)", "(YYYY-MM-DD)", "(INR)", "*"
    s = re.sub(r"\([^)]*\)", "", s)
    s = s.replace("*", "").strip().lower()
    s = re.sub(r"[^a-z0-9]+", "_", s)
    return s.strip("_")


def build_csv_bytes(
    headers: Sequence[str],
    rows: Sequence[Sequence[Any]],
    include_bom: bool = True,
) -> bytes:
    """Build UTF-8 CSV bytes with formula-injection protection."""
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(list(headers))
    for row in rows:
        writer.writerow([sanitize_spreadsheet_cell(c) for c in row])
    encoding = "utf-8-sig" if include_bom else "utf-8"
    return buf.getvalue().encode(encoding)


def build_xlsx_bytes(
    sheets: List[Dict[str, Any]],
) -> bytes:
    """
    Build a styled Excel (.xlsx) workbook from a list of sheet dicts:
      [{"name": "Users", "headers": [...], "rows": [[...], ...], "instructions": [...]}]
    """
    wb_cls, _, align_cls, font_cls, fill_cls, get_col_letter = _openpyxl_symbols()
    wb = wb_cls()
    # Remove default sheet once we add custom sheets
    default_ws = wb.active

    header_fill = fill_cls(start_color="4F46E5", end_color="4F46E5", fill_type="solid")
    header_font = font_cls(name="Calibri", size=11, bold=True, color="FFFFFF")
    cell_font = font_cls(name="Calibri", size=10, color="1E293B")
    alt_fill = fill_cls(start_color="F8FAFC", end_color="F8FAFC", fill_type="solid")

    for idx, sheet_cfg in enumerate(sheets):
        raw_name = str(sheet_cfg.get("name") or f"Sheet{idx + 1}")
        safe_name = re.sub(r"[\[\]:*?/\\]", "_", raw_name)[:31] or f"Sheet{idx + 1}"
        ws = wb.create_sheet(title=safe_name)

        headers = list(sheet_cfg.get("headers") or [])
        rows = list(sheet_cfg.get("rows") or [])

        if headers:
            ws.append(headers)
            for col_idx in range(1, len(headers) + 1):
                cell = ws.cell(row=1, column=col_idx)
                cell.fill = header_fill
                cell.font = header_font
                cell.alignment = align_cls(horizontal="left", vertical="center")
            ws.row_dimensions[1].height = 24
            ws.freeze_panes = "A2"

        for r_idx, row in enumerate(rows, start=2):
            sanitized = [sanitize_spreadsheet_cell(c) for c in row]
            ws.append(sanitized)
            for col_idx in range(1, len(headers) + 1):
                c = ws.cell(row=r_idx, column=col_idx)
                c.font = cell_font
                if r_idx % 2 == 1:
                    c.fill = alt_fill

        # Auto-size columns cleanly with sensible bounds
        for col_idx in range(1, max(len(headers), 1) + 1):
            col_letter = get_col_letter(col_idx)
            max_len = len(str(headers[col_idx - 1])) if col_idx - 1 < len(headers) else 12
            for row in rows[:200]:
                if col_idx - 1 < len(row) and row[col_idx - 1] is not None:
                    max_len = max(max_len, len(str(row[col_idx - 1])))
            ws.column_dimensions[col_letter].width = min(max(max_len + 4, 14), 45)

    if default_ws in wb.worksheets and len(wb.worksheets) > 1:
        wb.remove(default_ws)

    out = io.BytesIO()
    wb.save(out)
    out.seek(0)
    return out.getvalue()


def _cell_to_str(val: Any) -> str:
    if val is None:
        return ""
    if isinstance(val, datetime):
        return val.strftime("%Y-%m-%d")
    if isinstance(val, date):
        return val.strftime("%Y-%m-%d")
    if isinstance(val, float):
        if val.is_integer():
            return str(int(val))
        return str(val)
    return str(val).strip()


def parse_tabular_bytes(
    file_bytes: bytes,
    filename: str,
    sheet_name: Optional[str] = None,
) -> Tuple[List[str], List[Dict[str, str]]]:
    """
    Parse CSV or XLSX bytes into (raw_headers, normalized_row_dicts).
    Raises ValueError on empty, oversized, unsupported, or malformed files.
    """
    if not file_bytes:
        raise ValueError("Uploaded file is empty.")
    if len(file_bytes) > MAX_UPLOAD_BYTES:
        raise ValueError("Uploaded file exceeds the 10 MB size limit.")

    fname_lower = (filename or "").strip().lower()
    ext = fname_lower.rsplit(".", 1)[-1] if "." in fname_lower else ""

    if ext == "xlsx" or (not ext and file_bytes[:2] == b"PK"):
        _, load_wb, _, _, _, _ = _openpyxl_symbols()
        try:
            wb = load_wb(io.BytesIO(file_bytes), read_only=True, data_only=True)
        except Exception as e:
            raise ValueError(f"Invalid or corrupted Excel (.xlsx) file: {e}")

        try:
            ws = wb[sheet_name] if (sheet_name and sheet_name in wb.sheetnames) else wb.active
            if ws is None:
                raise ValueError("Excel workbook contains no sheets.")
            raw_rows = list(ws.iter_rows(values_only=True))
        finally:
            wb.close()

        if not raw_rows:
            raise ValueError("Excel sheet is empty.")
        # Find first non-empty row as header
        header_row_idx = None
        for idx, r in enumerate(raw_rows):
            if r and any(_cell_to_str(c) != "" for c in r):
                header_row_idx = idx
                break
        if header_row_idx is None:
            raise ValueError("Excel sheet contains no header row.")

        raw_headers = [_cell_to_str(c) for c in raw_rows[header_row_idx]]
        norm_headers = [normalize_header(h) for h in raw_headers]
        records: List[Dict[str, str]] = []
        for row_idx, r in enumerate(raw_rows[header_row_idx + 1 :], start=header_row_idx + 2):
            if not r or all(_cell_to_str(c) == "" for c in r):
                continue
            item: Dict[str, str] = {"_row_number": str(row_idx)}
            for c_idx, key in enumerate(norm_headers):
                if key:
                    val = _cell_to_str(r[c_idx]) if c_idx < len(r) else ""
                    item[key] = val
            records.append(item)
            if len(records) > MAX_UPLOAD_ROWS:
                raise ValueError(f"Upload exceeds maximum allowed limit of {MAX_UPLOAD_ROWS} rows per batch.")
        return raw_headers, records

    if ext in ("csv", "txt", ""):
        text = None
        for enc in ("utf-8-sig", "utf-8", "latin-1"):
            try:
                text = file_bytes.decode(enc)
                break
            except UnicodeDecodeError:
                continue
        if text is None:
            raise ValueError("Unable to decode CSV file. Please save as UTF-8 CSV.")

        reader = csv.reader(io.StringIO(text))
        all_rows = list(reader)
        # Skip leading empty lines
        while all_rows and all(str(c).strip() == "" for c in all_rows[0]):
            all_rows.pop(0)
        if not all_rows:
            raise ValueError("CSV file is empty.")

        raw_headers = [str(h).strip() for h in all_rows[0]]
        norm_headers = [normalize_header(h) for h in raw_headers]
        if not any(norm_headers):
            raise ValueError("CSV header row is empty or invalid.")

        records = []
        for row_idx, r in enumerate(all_rows[1:], start=2):
            if not r or all(str(c).strip() == "" for c in r):
                continue
            item = {"_row_number": str(row_idx)}
            for c_idx, key in enumerate(norm_headers):
                if key:
                    item[key] = str(r[c_idx]).strip() if c_idx < len(r) else ""
            records.append(item)
            if len(records) > MAX_UPLOAD_ROWS:
                raise ValueError(f"Upload exceeds maximum allowed limit of {MAX_UPLOAD_ROWS} rows per batch.")
        return raw_headers, records

    raise ValueError(f"Unsupported file format '.{ext}'. Please upload a .csv or .xlsx file.")


def parse_multi_sheet_xlsx(file_bytes: bytes) -> Dict[str, List[Dict[str, str]]]:
    """Parse all non-instruction sheets from a multi-sheet onboarding .xlsx workbook."""
    if not file_bytes:
        raise ValueError("Uploaded workbook is empty.")
    if len(file_bytes) > MAX_UPLOAD_BYTES:
        raise ValueError("Uploaded workbook exceeds the 10 MB size limit.")
    _, load_wb, _, _, _, _ = _openpyxl_symbols()
    try:
        wb = load_wb(io.BytesIO(file_bytes), read_only=True, data_only=True)
    except Exception as e:
        raise ValueError(f"Invalid Excel (.xlsx) workbook: {e}")

    result: Dict[str, List[Dict[str, str]]] = {}
    try:
        for sname in wb.sheetnames:
            if sname.strip().lower() in ("instructions", "readme", "guide"):
                continue
            ws = wb[sname]
            raw_rows = list(ws.iter_rows(values_only=True))
            if not raw_rows:
                result[sname] = []
                continue
            header_idx = None
            for idx, r in enumerate(raw_rows):
                if r and any(_cell_to_str(c) != "" for c in r):
                    header_idx = idx
                    break
            if header_idx is None:
                result[sname] = []
                continue
            norm_headers = [normalize_header(c) for c in raw_rows[header_idx]]
            sheet_records: List[Dict[str, str]] = []
            for r_idx, r in enumerate(raw_rows[header_idx + 1 :], start=header_idx + 2):
                if not r or all(_cell_to_str(c) == "" for c in r):
                    continue
                item = {"_row_number": str(r_idx)}
                for c_idx, key in enumerate(norm_headers):
                    if key:
                        item[key] = _cell_to_str(r[c_idx]) if c_idx < len(r) else ""
                sheet_records.append(item)
            result[sname] = sheet_records
    finally:
        wb.close()
    return result


def get_field(row: Dict[str, Any], *aliases: str, default: str = "") -> str:
    """Fetch first non-empty field matching any normalized or raw alias."""
    norm_lookup: Optional[Dict[str, Any]] = None
    for alias in aliases:
        if alias in row and row[alias] is not None and str(row[alias]).strip() != "":
            return str(row[alias]).strip()
        na = normalize_header(alias)
        if na in row and row[na] is not None and str(row[na]).strip() != "":
            return str(row[na]).strip()
        if norm_lookup is None:
            norm_lookup = {normalize_header(k): v for k, v in row.items()}
        if na in norm_lookup and norm_lookup[na] is not None and str(norm_lookup[na]).strip() != "":
            return str(norm_lookup[na]).strip()
    return default


def safe_int(val: Any, default: Optional[int] = None) -> Optional[int]:
    if val is None or str(val).strip() == "":
        return default
    try:
        return int(float(str(val).strip()))
    except (ValueError, TypeError):
        return default


def safe_float(val: Any, default: Optional[float] = None) -> Optional[float]:
    if val is None or str(val).strip() == "":
        return default
    try:
        cleaned = str(val).strip().replace(",", "").replace("₹", "").replace("$", "")
        return float(cleaned)
    except (ValueError, TypeError):
        return default


def safe_bool(val: Any, default: bool = False) -> bool:
    if val is None or str(val).strip() == "":
        return default
    if isinstance(val, bool):
        return val
    s = str(val).strip().lower()
    if s in ("1", "true", "yes", "y", "on"):
        return True
    if s in ("0", "false", "no", "n", "off"):
        return False
    return default


def safe_date_str(val: Any, default: Optional[str] = None) -> Optional[str]:
    if val is None or str(val).strip() == "":
        return default
    if isinstance(val, datetime):
        return val.strftime("%Y-%m-%d")
    if isinstance(val, date):
        return val.strftime("%Y-%m-%d")
    s = str(val).strip()
    for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y", "%Y/%m/%d", "%m/%d/%Y"):
        try:
            return datetime.strptime(s, fmt).strftime("%Y-%m-%d")
        except ValueError:
            continue
    return None
