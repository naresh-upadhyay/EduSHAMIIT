"""
Partner & Platform Calendar Recurrence Expansion, Scoped Occurrence Projection,
Availability, Summary Computation, and ICS/CSV Export Engine.
Mirrors Admin ERP (app/api/calendar.py) enterprise recurrence semantics cleanly.
"""

from __future__ import annotations

import calendar as std_calendar
import csv
import io
import json
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Set, Tuple
from zoneinfo import ZoneInfo

_WEEKDAY_MAP = {
    "MO": 0, "MON": 0, "MONDAY": 0,
    "TU": 1, "TUE": 1, "TUESDAY": 1,
    "WE": 2, "WED": 2, "WEDNESDAY": 2,
    "TH": 3, "THU": 3, "THURSDAY": 3,
    "FR": 4, "FRI": 4, "FRIDAY": 4,
    "SA": 5, "SAT": 5, "SATURDAY": 5,
    "SU": 6, "SUN": 6, "SUNDAY": 6,
}

_ICS_FREQ_MAP = {
    "daily": "DAILY",
    "weekdays": "WEEKLY",
    "weekly": "WEEKLY",
    "biweekly": "WEEKLY",
    "fortnightly": "WEEKLY",
    "monthly": "MONTHLY",
    "yearly": "YEARLY",
    "custom": "DAILY",
}


def parse_schedule_id_and_date(
    schedule_id: str,
    target_instance_date: Optional[str] = None,
) -> Tuple[str, Optional[str]]:
    raw = str(schedule_id or "").strip()
    inst_date = (target_instance_date or "").strip()[:10] or None
    if "_inst_" in raw:
        base_id, _, suffix = raw.partition("_inst_")
        if not inst_date and len(suffix) >= 10:
            inst_date = suffix[:10]
        return base_id.strip(), inst_date
    return raw, inst_date


def _parse_iso_dt(val: Any) -> Optional[datetime]:
    if val is None:
        return None
    if isinstance(val, datetime):
        return val if val.tzinfo is not None else val.replace(tzinfo=timezone.utc)
    s = str(val).strip()
    if not s:
        return None
    try:
        dt = datetime.fromisoformat(s.replace("Z", "+00:00"))
        return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)
    except Exception:
        return None


def _get_wk_day(val: Any) -> Optional[int]:
    if isinstance(val, int) and 0 <= val <= 6:
        return val
    s = str(val or "").strip().upper()
    if s in _WEEKDAY_MAP:
        return _WEEKDAY_MAP[s]
    if s.isdigit():
        num = int(s)
        if 0 <= num <= 6:
            return num
    return None


def _matches_rule(
    *,
    inst_local_date: date,
    orig_local_date: date,
    freq: str,
    interval: int,
    days_of_week: List[Any],
    target_day_of_month: int,
) -> bool:
    if inst_local_date < orig_local_date:
        return False

    if freq == "daily":
        diff_days = (inst_local_date - orig_local_date).days
        return diff_days >= 0 and (diff_days % interval == 0)

    if freq == "weekdays":
        return inst_local_date.weekday() in (0, 1, 2, 3, 4)

    if freq in ("weekly", "biweekly", "fortnightly"):
        eff_interval = 2 if freq in ("biweekly", "fortnightly") else interval
        # Use Monday-aligned weeks so multi-day weekly rules match accurately
        orig_week_start = orig_local_date - timedelta(days=orig_local_date.weekday())
        inst_week_start = inst_local_date - timedelta(days=inst_local_date.weekday())
        diff_weeks = (inst_week_start - orig_week_start).days // 7
        if diff_weeks < 0 or (diff_weeks % eff_interval != 0):
            return False
        wk_days = [d for d in (_get_wk_day(x) for x in (days_of_week or [])) if d is not None]
        if wk_days:
            return inst_local_date.weekday() in wk_days
        return inst_local_date.weekday() == orig_local_date.weekday()

    if freq == "monthly":
        diff_months = (inst_local_date.year - orig_local_date.year) * 12 + (inst_local_date.month - orig_local_date.month)
        if diff_months < 0 or (diff_months % interval != 0):
            return False
        max_day = std_calendar.monthrange(inst_local_date.year, inst_local_date.month)[1]
        expected_day = min(target_day_of_month, max_day)
        return inst_local_date.day == expected_day

    if freq == "yearly":
        diff_years = inst_local_date.year - orig_local_date.year
        if diff_years < 0 or (diff_years % interval != 0):
            return False
        if inst_local_date.month != orig_local_date.month:
            return False
        max_day = std_calendar.monthrange(inst_local_date.year, inst_local_date.month)[1]
        expected_day = min(orig_local_date.day, max_day)
        return inst_local_date.day == expected_day

    if freq == "custom":
        wk_days = [d for d in (_get_wk_day(x) for x in (days_of_week or [])) if d is not None]
        if wk_days:
            orig_week_start = orig_local_date - timedelta(days=orig_local_date.weekday())
            inst_week_start = inst_local_date - timedelta(days=inst_local_date.weekday())
            diff_weeks = (inst_week_start - orig_week_start).days // 7
            return diff_weeks >= 0 and (diff_weeks % interval == 0) and inst_local_date.weekday() in wk_days
        diff_days = (inst_local_date - orig_local_date).days
        return diff_days >= 0 and (diff_days % interval == 0)

    return False


def _resolve_actor_identity_tokens(
    actor_id: Optional[str] = None,
    actor_ids: Optional[List[Any]] = None,
    actor_email: Optional[str] = None,
) -> Tuple[Set[str], str]:
    id_set: Set[str] = set()
    for raw in ([actor_id] + list(actor_ids or [])):
        s = str(raw or "").strip().lower()
        if s and s not in ("none", "null"):
            id_set.add(s)
    email_l = str(actor_email or "").strip().lower()
    return id_set, email_l


def _matches_actor_schedule(
    item: Dict[str, Any],
    id_set: Set[str],
    email_l: str,
) -> Tuple[bool, str]:
    if not id_set and not email_l:
        return False, "pending"
    org_candidates = {
        str(item.get("organizer_id") or "").strip().lower(),
        str(item.get("organizer_master_user_id") or "").strip().lower(),
        str(item.get("organizer_auth_user_id") or "").strip().lower(),
        str(item.get("created_by") or "").strip().lower(),
    } - {"", "none", "null"}
    org_email = str(item.get("organizer_email") or "").strip().lower()
    is_org = bool(id_set & org_candidates) or (bool(email_l) and org_email == email_l)

    t_uids = {
        str(x).strip().lower()
        for x in (item.get("target_user_ids") or [])
        if str(x or "").strip()
    }
    in_targets = bool(id_set & t_uids)

    matched_rsvp: Optional[str] = None
    is_part = False
    for p in (item.get("participants") or []):
        if not isinstance(p, dict):
            continue
        p_ids = {
            str(p.get("user_id") or "").strip().lower(),
            str(p.get("master_user_id") or "").strip().lower(),
            str(p.get("auth_user_id") or "").strip().lower(),
        } - {"", "none", "null"}
        p_email = str(p.get("email") or "").strip().lower()
        if (id_set & p_ids) or (email_l and p_email == email_l):
            is_part = True
            matched_rsvp = str(p.get("rsvp_status") or p.get("status") or "pending").strip().lower() or "pending"
            break

    if not matched_rsvp:
        for r in (item.get("rsvps") or []):
            if not isinstance(r, dict):
                continue
            r_uid = str(r.get("user_id") or "").strip().lower()
            if r_uid and r_uid in id_set:
                is_part = True
                matched_rsvp = str(r.get("rsvp_status") or r.get("status") or "pending").strip().lower() or "pending"
                break

    if not matched_rsvp and is_org:
        matched_rsvp = "accepted"

    return (is_org or is_part or in_targets), (matched_rsvp or "pending")


def expand_platform_schedules(
    rows: List[Dict[str, Any]],
    *,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    priority: Optional[str] = None,
    status: Optional[str] = None,
    schedule_type: Optional[str] = None,
    category: Optional[str] = None,
    assigned_to_me: bool = False,
    actor_id: Optional[str] = None,
    actor_ids: Optional[List[Any]] = None,
    actor_email: Optional[str] = None,
) -> List[Dict[str, Any]]:
    now_utc = datetime.now(timezone.utc)
    req_start = _parse_iso_dt(start_date) or (now_utc - timedelta(days=30))
    req_end = _parse_iso_dt(end_date) or (now_utc + timedelta(days=90))
    if req_end < req_start:
        req_end = req_start + timedelta(days=1)

    override_dates_by_parent: Dict[str, Set[str]] = {}
    base_rows: List[Dict[str, Any]] = []
    recurring_masters: List[Dict[str, Any]] = []

    for raw in (rows or []):
        if not isinstance(raw, dict):
            continue
        r = dict(raw)
        is_rec = bool(r.get("is_recurring")) or (
            isinstance(r.get("recurrence"), dict)
            and str((r.get("recurrence") or {}).get("frequency") or "none").lower() not in ("", "none")
        )
        exc_type = str(r.get("recurrence_exception_type") or "none").lower()
        parent_id = str(r.get("recurring_parent_id") or "")

        if parent_id and exc_type == "override":
            st = _parse_iso_dt(r.get("start_time"))
            tz_str = str(r.get("timezone") or "Asia/Kolkata")
            try:
                local_tz = ZoneInfo(tz_str)
            except Exception:
                local_tz = ZoneInfo("Asia/Kolkata")
            inst_d = str(r.get("original_instance_date") or "")[:10]
            if not inst_d and st:
                inst_d = st.astimezone(local_tz).date().isoformat()
            if inst_d:
                override_dates_by_parent.setdefault(parent_id, set()).add(inst_d)
            r["is_recurrence_instance"] = True
            r["parent_schedule_id"] = parent_id
            if inst_d and not r.get("original_instance_date"):
                r["original_instance_date"] = inst_d
            base_rows.append(r)
            continue

        if is_rec and not parent_id:
            recurring_masters.append(r)
        else:
            st = _parse_iso_dt(r.get("start_time"))
            et = _parse_iso_dt(r.get("end_time")) or st
            if st and et and (et >= req_start and st <= req_end):
                base_rows.append(r)
            elif not st:
                base_rows.append(r)

    expanded_rows: List[Dict[str, Any]] = list(base_rows)

    for rec in recurring_masters:
        rec_rule = rec.get("recurrence") if isinstance(rec.get("recurrence"), dict) else {}
        freq = str(rec_rule.get("frequency") or "none").lower().strip()
        if freq in ("", "none"):
            st = _parse_iso_dt(rec.get("start_time"))
            et = _parse_iso_dt(rec.get("end_time")) or st
            if st and et and et >= req_start and st <= req_end:
                expanded_rows.append(rec)
            continue

        orig_start = _parse_iso_dt(rec.get("start_time"))
        orig_end = _parse_iso_dt(rec.get("end_time"))
        if not orig_start:
            continue
        if not orig_end or orig_end < orig_start:
            orig_end = orig_start + timedelta(hours=1)
        duration = orig_end - orig_start

        tz_str = str(rec.get("timezone") or "Asia/Kolkata")
        try:
            local_tz = ZoneInfo(tz_str)
        except Exception:
            local_tz = ZoneInfo("Asia/Kolkata")

        orig_local_dt = orig_start.astimezone(local_tz)
        orig_local_date = orig_local_dt.date()
        orig_local_time = orig_local_dt.time()

        try:
            interval = max(1, int(rec_rule.get("interval") or 1))
        except Exception:
            interval = 1

        days_of_week = rec_rule.get("days_of_week") if isinstance(rec_rule.get("days_of_week"), list) else []
        try:
            day_of_month = int(rec_rule.get("day_of_month") or orig_local_date.day)
        except Exception:
            day_of_month = orig_local_date.day

        end_type = str(rec_rule.get("end_type") or "never").lower().strip()
        try:
            end_count = int(rec_rule.get("end_count") or 1000)
        except Exception:
            end_count = 1000

        rec_limit: Optional[date] = None
        raw_end_dt = rec_rule.get("end_date")
        if raw_end_dt:
            try:
                rec_limit = date.fromisoformat(str(raw_end_dt).strip()[:10])
            except Exception:
                rec_limit = None

        exc_dates: Set[str] = set()
        for raw_exc_list in (rec.get("recurrence_exdates"), rec_rule.get("exceptions")):
            if isinstance(raw_exc_list, list):
                for item in raw_exc_list:
                    d_str = str(item or "").strip().strip('"\'')[:10]
                    if d_str:
                        exc_dates.add(d_str)

        master_id = str(rec.get("id"))
        overridden_dates = override_dates_by_parent.get(master_id, set())

        req_end_local_date = req_end.astimezone(local_tz).date() + timedelta(days=1)
        hard_cap_date = orig_local_date + timedelta(days=366 * 3)
        end_projection_day = min(req_end_local_date, hard_cap_date)
        if rec_limit and rec_limit < end_projection_day:
            end_projection_day = rec_limit

        cur_day = orig_local_date
        occurrence_idx = 0

        while cur_day <= end_projection_day:
            if rec_limit and cur_day > rec_limit:
                break

            matches = _matches_rule(
                inst_local_date=cur_day,
                orig_local_date=orig_local_date,
                freq=freq,
                interval=interval,
                days_of_week=days_of_week,
                target_day_of_month=day_of_month,
            )
            if matches:
                occurrence_idx += 1
                if end_type == "after_count" and occurrence_idx > end_count:
                    break
                if occurrence_idx > 1000:
                    break

                inst_local_str = cur_day.isoformat()
                if inst_local_str not in exc_dates and inst_local_str not in overridden_dates:
                    inst_local_dt = datetime.combine(cur_day, orig_local_time, tzinfo=local_tz)
                    inst_start_utc = inst_local_dt.astimezone(timezone.utc)
                    inst_end_utc = inst_start_utc + duration

                    if inst_end_utc >= req_start and inst_start_utc <= req_end:
                        inst_dict = dict(rec)
                        if cur_day == orig_local_date:
                            inst_dict["id"] = master_id
                            inst_dict["is_recurrence_instance"] = False
                        else:
                            inst_dict["id"] = f"{master_id}_inst_{inst_local_str}"
                            inst_dict["is_recurrence_instance"] = True
                        inst_dict["parent_schedule_id"] = master_id
                        inst_dict["original_instance_date"] = inst_local_str
                        inst_dict["start_time"] = inst_start_utc.isoformat()
                        inst_dict["end_time"] = inst_end_utc.isoformat()
                        inst_dict["start_time_utc"] = inst_start_utc.isoformat()
                        inst_dict["end_time_utc"] = inst_end_utc.isoformat()
                        expanded_rows.append(inst_dict)

            cur_day += timedelta(days=1)

    # Deduplicate (prefer DB override over generated instance) and apply filters
    unique_map: Dict[str, Dict[str, Any]] = {}
    for item in expanded_rows:
        pid = str(item.get("recurring_parent_id") or item.get("parent_schedule_id") or item.get("id"))
        dt_str = str(item.get("original_instance_date") or "")[:10]
        if not dt_str:
            st = _parse_iso_dt(item.get("start_time"))
            tz_str = str(item.get("timezone") or "Asia/Kolkata")
            try:
                dt_str = st.astimezone(ZoneInfo(tz_str)).date().isoformat() if st else ""
            except Exception:
                dt_str = st.date().isoformat() if st else ""
        key = f"{pid}_{dt_str}"
        is_ov = (item.get("recurrence_exception_type") == "override") or (item.get("recurring_parent_id") is not None)
        if key not in unique_map:
            unique_map[key] = item
        elif is_ov and not (
            unique_map[key].get("recurrence_exception_type") == "override"
            or unique_map[key].get("recurring_parent_id") is not None
        ):
            unique_map[key] = item

    filtered: List[Dict[str, Any]] = []
    p_prio = (priority or "").strip().lower()
    p_stat = (status or "").strip().lower()
    p_type = (schedule_type or "").strip().lower()
    p_cat = (category or "").strip().lower()
    id_set, email_l = _resolve_actor_identity_tokens(actor_id=actor_id, actor_ids=actor_ids, actor_email=actor_email)

    for item in unique_map.values():
        if p_prio and p_prio != "all":
            if str(item.get("priority") or "").lower() != p_prio:
                continue
        if p_stat and p_stat != "all":
            if str(item.get("status") or "").lower() != p_stat:
                continue
        if p_type and p_type != "all":
            st_l = str(item.get("schedule_type") or "").lower()
            et_l = str(item.get("event_type") or "").lower()
            if p_type not in st_l and p_type != et_l:
                continue
        if p_cat and p_cat != "all":
            cat_l = str(item.get("category") or "").lower()
            st_l = str(item.get("schedule_type") or "").lower()
            if p_cat not in cat_l and p_cat not in st_l:
                continue
        if assigned_to_me and (id_set or email_l):
            matched, _ = _matches_actor_schedule(item, id_set, email_l)
            if not matched:
                continue
        filtered.append(item)

    filtered.sort(key=lambda x: str(x.get("start_time") or ""))
    return filtered


def project_virtual_instance_detail(
    detail: Dict[str, Any],
    instance_date_str: Optional[str],
) -> Dict[str, Any]:
    if not instance_date_str or not isinstance(detail, dict):
        return detail
    if detail.get("recurring_parent_id"):
        return detail
    try:
        target_d = date.fromisoformat(instance_date_str[:10])
    except Exception:
        return detail

    st = _parse_iso_dt(detail.get("start_time"))
    et = _parse_iso_dt(detail.get("end_time"))
    if not st:
        return detail
    duration = (et - st) if et and et >= st else timedelta(hours=1)
    tz_str = str(detail.get("timezone") or "Asia/Kolkata")
    try:
        local_tz = ZoneInfo(tz_str)
    except Exception:
        local_tz = ZoneInfo("Asia/Kolkata")

    orig_local = st.astimezone(local_tz)
    proj_local = datetime.combine(target_d, orig_local.time(), tzinfo=local_tz)
    proj_start_utc = proj_local.astimezone(timezone.utc)
    proj_end_utc = proj_start_utc + duration

    master_id = str(detail.get("id"))
    projected = dict(detail)
    projected["parent_schedule_id"] = master_id
    projected["original_instance_date"] = target_d.isoformat()
    projected["is_recurrence_instance"] = target_d != orig_local.date()
    if target_d != orig_local.date():
        projected["id"] = f"{master_id}_inst_{target_d.isoformat()}"
    projected["start_time"] = proj_start_utc.isoformat()
    projected["end_time"] = proj_end_utc.isoformat()
    projected["start_time_utc"] = proj_start_utc.isoformat()
    projected["end_time_utc"] = proj_end_utc.isoformat()
    return projected


def compute_expanded_summary(
    base_summary: Dict[str, Any],
    expanded_items: List[Dict[str, Any]],
    actor_id: Optional[str] = None,
    actor_ids: Optional[List[Any]] = None,
    actor_email: Optional[str] = None,
) -> Dict[str, Any]:
    out = dict(base_summary or {})
    now_utc = datetime.now(timezone.utc)
    local_tz = ZoneInfo("Asia/Kolkata")
    now_local = now_utc.astimezone(local_tz)
    today_d = now_local.date()
    monday_d = today_d - timedelta(days=today_d.weekday())
    sunday_d = monday_d + timedelta(days=6)
    today_start_utc = datetime.combine(today_d, datetime.min.time(), tzinfo=local_tz).astimezone(timezone.utc)

    today_cnt = 0
    week_cnt = 0
    upcoming: List[Dict[str, Any]] = []
    cat_counts: Dict[str, int] = {}
    id_set, email_l = _resolve_actor_identity_tokens(actor_id=actor_id, actor_ids=actor_ids, actor_email=actor_email)

    assigned_by_id: Dict[str, Dict[str, Any]] = {}
    for row in (out.get("assigned_to_me") or []):
        if isinstance(row, dict) and row.get("id"):
            assigned_by_id[str(row["id"])] = dict(row)

    for it in expanded_items:
        if str(it.get("status") or "").lower() in ("cancelled", "declined"):
            continue
        st = _parse_iso_dt(it.get("start_time"))
        et = _parse_iso_dt(it.get("end_time")) or st
        if not st:
            continue
        st_local = st.astimezone(local_tz).date()
        if st_local == today_d:
            today_cnt += 1
        if monday_d <= st_local <= sunday_d:
            week_cnt += 1
            st_label = str(it.get("schedule_type") or it.get("category") or "Operations").strip()
            cat_counts[st_label] = cat_counts.get(st_label, 0) + 1
        if st >= now_utc and len(upcoming) < 8:
            upcoming.append({
                "id": it.get("id"),
                "title": it.get("title"),
                "schedule_type": it.get("schedule_type"),
                "start_time": it.get("start_time"),
                "end_time": it.get("end_time"),
                "color": it.get("color"),
                "location_name": it.get("location_name"),
            })
        if id_set or email_l:
            matched, my_rsvp = _matches_actor_schedule(it, id_set, email_l)
            is_active_or_pending = (et >= today_start_utc) or (
                et >= (now_utc - timedelta(days=30)) and my_rsvp in ("pending", "awaiting", "invited", "tentative")
            )
            if matched and is_active_or_pending and it.get("id"):
                sid = str(it["id"])
                if sid not in assigned_by_id:
                    assigned_by_id[sid] = {
                        "id": sid,
                        "title": it.get("title"),
                        "description": it.get("description"),
                        "schedule_type": it.get("schedule_type"),
                        "category": it.get("category"),
                        "color": it.get("color"),
                        "priority": it.get("priority"),
                        "status": it.get("status"),
                        "start_time": it.get("start_time"),
                        "end_time": it.get("end_time"),
                        "location_name": it.get("location_name"),
                        "room": it.get("room"),
                        "organizer_id": it.get("organizer_id"),
                        "assigner_name": it.get("organizer_name") or "Organizer",
                        "rsvp_status": my_rsvp,
                        "participants": it.get("participants") or [],
                        "target_user_ids": it.get("target_user_ids") or [],
                    }

    merged_assigned = sorted(
        assigned_by_id.values(),
        key=lambda x: str(x.get("start_time") or ""),
    )[:25]

    out["today_count"] = today_cnt
    out["week_count"] = week_cnt
    out["total_this_week"] = week_cnt
    if id_set or email_l:
        out["assigned_to_me"] = merged_assigned
        out["assigned_to_me_count"] = len(merged_assigned)
        out["pending_invitations"] = [
            x for x in merged_assigned
            if str(x.get("rsvp_status") or "pending").lower() in ("pending", "awaiting", "invited")
        ]
    out["upcoming_schedules"] = upcoming
    out["category_breakdown"] = [{"name": k, "count": v} for k, v in sorted(cat_counts.items(), key=lambda kv: -kv[1])]
    return out


def build_calendar_export(
    items: List[Dict[str, Any]],
    *,
    fmt: str = "ics",
    product_name: str = "SHAMIIT Operations Calendar",
) -> Tuple[str, str, str]:
    clean_fmt = (fmt or "ics").strip().lower()
    if clean_fmt == "csv":
        out = io.StringIO()
        writer = csv.writer(out)
        writer.writerow([
            "Title", "Schedule Type", "Category", "Start Time", "End Time",
            "Timezone", "Recurring", "Location", "Virtual Link", "Status", "Priority",
        ])
        for r in items:
            writer.writerow([
                r.get("title") or "",
                r.get("schedule_type") or "",
                r.get("category") or "",
                r.get("start_time") or "",
                r.get("end_time") or "",
                r.get("timezone") or "Asia/Kolkata",
                "Yes" if r.get("is_recurring") else "No",
                r.get("location_name") or r.get("room") or "",
                r.get("virtual_meeting_url") or "",
                r.get("status") or "",
                r.get("priority") or "normal",
            ])
        return out.getvalue(), "text/csv", "shamiit_calendar.csv"

    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        f"PRODID:-//SHAMIIT//{product_name}//EN",
        "CALSCALE:GREGORIAN",
        "METHOD:PUBLISH",
    ]
    now_stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    for r in items:
        st_dt = _parse_iso_dt(r.get("start_time"))
        et_dt = _parse_iso_dt(r.get("end_time")) or (st_dt + timedelta(hours=1) if st_dt else None)
        if not st_dt or not et_dt:
            continue
        st_ics = st_dt.astimezone(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        et_ics = et_dt.astimezone(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        lines.extend([
            "BEGIN:VEVENT",
            f"UID:{r.get('id')}@shamiit.com",
            f"DTSTAMP:{now_stamp}",
            f"DTSTART:{st_ics}",
            f"DTEND:{et_ics}",
            f"SUMMARY:{str(r.get('title') or '').replace(chr(10), ' ')}",
            f"DESCRIPTION:{str(r.get('description') or '').replace(chr(10), ' ')}",
            f"LOCATION:{str(r.get('location_name') or r.get('room') or '').replace(chr(10), ' ')}",
            f"STATUS:{str(r.get('status') or 'CONFIRMED').upper()}",
        ])
        rec = r.get("recurrence") if isinstance(r.get("recurrence"), dict) else None
        if r.get("is_recurring") and rec and not r.get("recurring_parent_id"):
            freq_raw = str(rec.get("frequency") or "").lower()
            ics_freq = _ICS_FREQ_MAP.get(freq_raw)
            if ics_freq:
                parts = [f"FREQ={ics_freq}"]
                interval = int(rec.get("interval") or 1)
                if freq_raw in ("biweekly", "fortnightly"):
                    interval = 2
                if interval > 1:
                    parts.append(f"INTERVAL={interval}")
                if freq_raw == "weekdays":
                    parts.append("BYDAY=MO,TU,WE,TH,FR")
                elif isinstance(rec.get("days_of_week"), list) and rec["days_of_week"]:
                    days = [str(d).upper()[:2] for d in rec["days_of_week"] if str(d).strip()]
                    if days:
                        parts.append(f"BYDAY={','.join(days)}")
                end_type = str(rec.get("end_type") or "never").lower()
                if end_type == "after_count" and rec.get("end_count"):
                    parts.append(f"COUNT={int(rec['end_count'])}")
                elif end_type in ("until_date", "on_date") and rec.get("end_date"):
                    d_clean = str(rec["end_date"]).replace("-", "")[:8]
                    if len(d_clean) == 8:
                        parts.append(f"UNTIL={d_clean}T235959Z")
                lines.append(f"RRULE:{';'.join(parts)}")
        lines.append("END:VEVENT")
    lines.append("END:VCALENDAR")
    return "\r\n".join(lines), "text/calendar", "shamiit_calendar.ics"
