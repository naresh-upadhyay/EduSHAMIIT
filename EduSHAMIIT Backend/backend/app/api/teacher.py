from fastapi import APIRouter, Depends, Query, HTTPException, UploadFile, File, Form, Request
from typing import Optional
from datetime import datetime, timezone
import asyncio
import httpx
import uuid

from app.middleware.auth import get_current_user, require_institute_id, require_exam_access, require_module_rbac
from app.services.supabase_client import get_supabase
from app.cache.redis_client import get_cached, set_cached, invalidate_cache
from app.config import settings
from app.models import QuestionType

router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("academic_teacher_portal.screen.dashboard.view", "academic_teacher_portal.screen.classes.view", "users.screen.main.view", "staff_payroll.screen.staff_registry.view"),
        create_keys=("academic_teacher_portal.screen.homework.create", "academic_teacher_portal.screen.attendance.create", "academic_teacher_portal.screen.exams.create", "academic_teacher_portal.screen.lms.create", "academic_teacher_portal.screen.notices.create", "academic_teacher_portal.screen.gradebook.create", "academic_teacher_portal.screen.achievements.create"),
        update_keys=("academic_teacher_portal.screen.homework.update", "academic_teacher_portal.screen.attendance.update", "academic_teacher_portal.screen.exams.update", "academic_teacher_portal.screen.lms.update", "academic_teacher_portal.screen.profile.update", "academic_teacher_portal.screen.gradebook.update"),
        delete_keys=("academic_teacher_portal.screen.homework.delete", "academic_teacher_portal.screen.exams.delete", "academic_teacher_portal.screen.lms.delete"),
        block_non_staff_writes=True,
    ))])
@router.get("/profile")
async def teacher_get_profile(user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    prof_res = await sb.table("profiles").select("*").eq("id", user["id"]).maybe_single().aexecute()
    p = prof_res.data or {}
    docs_res = await sb.table("documents").select("id, document_type, file_name, file_url, verification_status").eq("user_id", user["id"]).aexecute()
    data = {
        "id": p.get("id") or user["id"],
        "full_name": p.get("full_name", ""),
        "name": p.get("full_name", ""),
        "email": p.get("email", user.get("email", "")),
        "phone": p.get("phone", ""),
        "department": p.get("department", ""),
        "designation": p.get("designation", ""),
        "employee_id": p.get("employee_id", ""),
        "qualification": p.get("qualification", ""),
        "specialization": p.get("specialization", ""),
        "bio": p.get("bio", ""),
        "address": p.get("address", ""),
        "gender": p.get("gender", ""),
        "date_of_birth": str(p.get("date_of_birth", "")) if p.get("date_of_birth") else "",
        "blood_group": p.get("blood_group", ""),
        "avatar_url": p.get("avatar_url"),
        "profile_image_url": p.get("avatar_url"),
        "documents": docs_res.data or [],
    }
    return {"success": True, "institute_id": institute_id, "data": data}


@router.patch("/profile")
async def teacher_update_profile(request: dict, user=Depends(get_current_user), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    allowed = {"full_name", "phone", "email", "department", "designation", "qualification", "specialization", "bio", "address", "gender", "date_of_birth", "blood_group"}
    update_data = {k: v for k, v in (request or {}).items() if k in allowed}
    if not update_data:
        raise HTTPException(status_code=400, detail="No valid fields provided for update")
    update_data["updated_at"] = datetime.now(timezone.utc).isoformat()
    await sb.table("profiles").update(update_data).eq("id", user["id"]).aexecute()
    return await teacher_get_profile(user=user, institute_id=institute_id)


@router.post("/profile/avatar")
async def teacher_upload_avatar(
    avatar: UploadFile = File(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    image_bytes = await avatar.read()
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Empty image file")
    ext = "png" if (avatar.filename or "").lower().endswith(".png") else "jpg"
    storage_path = f"avatars/{user['id']}.{ext}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": avatar.content_type or f"image/{ext}",
        "x-upsert": "true",
    }
    async with httpx.AsyncClient(timeout=30.0) as hc:
        up = await hc.post(storage_url, headers=headers, content=image_bytes)
    if up.status_code not in (200, 201):
        raise HTTPException(status_code=500, detail=f"Storage upload failed: {up.text}")
    from app.middleware.auth import get_public_supabase_url
    public_url = f"{get_public_supabase_url(supabase_url)}/storage/v1/object/public/{storage_path}?t={int(datetime.now(timezone.utc).timestamp())}"
    await get_supabase().table("profiles").update({"avatar_url": public_url}).eq("id", user["id"]).aexecute()
    return {"success": True, "data": {"avatar_url": public_url}}


@router.post("/profile/document")
async def teacher_upload_document(
    document: UploadFile = File(...),
    document_type: str = Form(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    file_bytes = await document.read()
    if not file_bytes:
        raise HTTPException(status_code=400, detail="Empty file")
    doc_id = str(uuid.uuid4())
    ext = document.filename.split(".")[-1].lower() if document.filename and "." in document.filename else "pdf"
    storage_path = f"documents/{user['id']}/{doc_id}.{ext}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": document.content_type or "application/octet-stream",
        "x-upsert": "true",
    }
    async with httpx.AsyncClient(timeout=30.0) as hc:
        up = await hc.post(storage_url, headers=headers, content=file_bytes)
    if up.status_code not in (200, 201):
        raise HTTPException(status_code=500, detail=f"Storage upload failed: {up.text}")
    from app.middleware.auth import get_public_supabase_url
    public_url = f"{get_public_supabase_url(supabase_url)}/storage/v1/object/public/{storage_path}"
    doc_data = {"id": doc_id, "institute_id": institute_id, "user_id": user["id"], "document_type": document_type, "file_name": document.filename or f"{doc_id}.{ext}", "file_url": public_url, "verification_status": "pending"}
    await get_supabase().table("documents").insert(doc_data).aexecute()
    return {"success": True, "data": doc_data}


def _normalize_question_type(q_type):
    if not q_type:
        return "mcq"
    q = str(q_type).lower().strip()
    if q in ("single_select", "multiple_choice", "single_correct", "mcq"):
        return "mcq"
    if q in ("multi_select", "multi_correct"):
        return "multi_select"
    if q in ("short", "short_answer"):
        return "short_answer"
    if q in ("long", "long_answer", "essay"):
        return "long_answer"
    if q in ("true_false", "boolean"):
        return "true_false"
    if q in ("fill_blanks", "fill_in_the_blank", "fill_in_the_blanks", "fill_blank"):
        return "fill_blanks"
    if q in ("match_following", "match_the_following", "matching"):
        return "match_following"
    if q in ("assertion_reason", "assertion_and_reason"):
        return "assertion_reason"
    if q in ("case_study", "passage", "comprehension"):
        return "case_study"
    if q in ("numerical", "numeric", "problem"):
        return "numerical"
    if q in ("descriptive", "subjective"):
        return "descriptive"
    if q in ("diagram", "image", "diagram_image", "diagram_based", "image_based"):
        return "diagram"
    if q in ("practical", "oral", "viva", "activity"):
        return "practical"
    return q


def _calculate_grade(pct):
    if pct >= 90: return "A+"
    elif pct >= 80: return "A"
    elif pct >= 70: return "B+"
    elif pct >= 60: return "B"
    elif pct >= 50: return "C"
    elif pct >= 40: return "D"
    else: return "F"


@router.get("/classes")
async def teacher_classes(user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    cached = await get_cached(institute_id, "teacher_classes", user["id"])
    if cached:
        return cached

    sb = get_supabase()
    if user.get("role") == "teacher":
        res = await sb.rpc("get_teacher_classes_with_counts", {
            "p_institute_id": institute_id,
            "p_teacher_id": user["id"]
        }).aexecute()
        classes_data = res.data or []
    else:
        # Admin or management role: fetch all institute classes from academic_classes & academic_sections (Class Management SSOT)
        sec_res = await sb.rpc("sp_get_exam_classes_and_sections", {"p_institute_id": institute_id}).aexecute()
        raw_sec = sec_res.data if sec_res else None
        if isinstance(raw_sec, list):
            sec_data = raw_sec
        elif isinstance(raw_sec, dict):
            sec_data = raw_sec.get("classes", [])
        else:
            sec_data = []
        classes_data = []
        for c in sec_data:
            c_name = c.get("name", "")
            sections = c.get("sections") or []
            if sections:
                for s in sections:
                    classes_data.append({
                        "id": s.get("id"),
                        "class_id": c.get("id"),
                        "name": c_name,
                        "section": s.get("name", ""),
                        "code": s.get("code", ""),
                        "display_name": f"{c_name} - {s.get('name', '')}".strip(" -"),
                        "student_count": 0,
                    })
            else:
                classes_data.append({
                    "id": c.get("id"),
                    "class_id": c.get("id"),
                    "name": c_name,
                    "section": "",
                    "code": c.get("code", ""),
                    "display_name": c_name,
                    "student_count": 0,
                })
    
    result = {"success": True, "institute_id": institute_id, "data": {"classes": classes_data}}
    await set_cached(institute_id, "teacher_classes", result, user["id"], ttl=300)
    return result


@router.get("/subjects")
async def teacher_subjects(
    class_name: Optional[str] = None,
    all_subjects: Optional[bool] = False,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    query = sb.table("subjects").select("*").eq("institute_id", institute_id)
    if class_name:
        query = query.eq("class", class_name)
    elif not all_subjects and user.get("role") == "teacher":
        classes_res = await sb.table("timetable").select("class").eq("institute_id", institute_id).eq("teacher_id", user["id"]).aexecute()
        teacher_classes = list({row["class"] for row in classes_res.data if row.get("class")})
        if teacher_classes:
            query = query.in_("class", teacher_classes)
        else:
            query = query.eq("teacher_id", user["id"])
    subjects = (await query.order("name").aexecute()).data or []
    return {"success": True, "institute_id": institute_id, "data": {"subjects": subjects}}



@router.post("/exams/create")
@router.post("/exams")
async def create_exam(request: dict, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    if not (request.get("title") or "").strip():
        raise HTTPException(status_code=422, detail="title is required")
    print("Incoming create_exam payload:", request)
    sb = get_supabase()
    
    # 2. Map class / class_id to target_classes
    target_classes = request.get("target_classes")
    if not target_classes:
        class_val = request.get("class") or request.get("class_id")
        if class_val:
            target_classes = [class_val]

    # 1. Map subject name to subject_id if needed
    subject_id = request.get("subject_id")
    subject_name = request.get("subject_name") or request.get("subject")
    if not subject_id and subject_name:
        subj_acad = await sb.table("academic_subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name).is_("deleted_at", "null").limit(1).maybe_single().aexecute()
        if subj_acad.data:
            subject_id = subj_acad.data["id"]
        else:
            class_val = target_classes[0] if (target_classes and len(target_classes) > 0) else None
            subj_query = sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name)
            if class_val:
                subj_query = subj_query.eq("class", class_val)
            subj_res = await subj_query.limit(1).maybe_single().aexecute()
            if subj_res.data:
                subject_id = subj_res.data["id"]
            else:
                subj_res_fallback = await sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name).limit(1).maybe_single().aexecute()
                if subj_res_fallback.data:
                    subject_id = subj_res_fallback.data["id"]

    # Verify teacher is assigned to these target classes (only strictly checked for teacher role)
    if target_classes and user.get("role") == "teacher":
        tt_res = await sb.table("timetable").select("class").eq("institute_id", institute_id).eq("teacher_id", user["id"]).aexecute()
        assigned_classes = {row["class"].strip().upper() for row in (tt_res.data or []) if row.get("class")}
        for tc in target_classes:
            if tc.strip().upper() not in assigned_classes:
                raise HTTPException(
                    status_code=403,
                    detail=f"You are not authorized to create exams for class '{tc}'. You are only assigned to: {', '.join(assigned_classes)}"
                )
            
    # 3. Ensure start_time and end_time are set
    exam_date = request.get("exam_date")
    start_time = request.get("start_time")
    
    # extract duration digits from string if it comes as "90 mins"
    dur_val = request.get("duration_minutes") or request.get("duration") or 90
    if isinstance(dur_val, str):
        # find digits in string
        digits = "".join([c for c in dur_val if c.isdigit()])
        duration_minutes = int(digits) if digits else 90
    else:
        duration_minutes = int(dur_val)
    
    if not start_time and exam_date:
        start_time = f"{exam_date}T09:00:00"
        
    if start_time:
        try:
            from datetime import timedelta, timezone
            def parse_to_utc_dt(s: str) -> datetime:
                if not s:
                    return None
                if s.endswith("Z"):
                    s = s[:-1] + "+00:00"
                try:
                    dt = datetime.fromisoformat(s)
                except ValueError:
                    from dateutil.parser import parse
                    dt = parse(s)
                if dt.tzinfo is None:
                    # Naive datetime. Assume Indian Standard Time (+5:30)
                    dt = dt.replace(tzinfo=timezone(timedelta(hours=5, minutes=30)))
                return dt.astimezone(timezone.utc)

            start_dt = parse_to_utc_dt(start_time)
            start_time = start_dt.isoformat()
            end_time = (start_dt + timedelta(minutes=duration_minutes)).isoformat()
        except Exception as e:
            print("Error parsing start_time in backend:", e)
            end_time = None
    else:
        end_time = None
        
    venue = request.get("venue")
    if not venue:
        venue = "Online Portal" if request.get("exam_type") == "online" else "Classroom"
        
    status_val = request.get("status") or "new"
    if status_val in ("published", "scheduled", "ready"):
        raise HTTPException(
            status_code=400,
            detail="Cannot schedule or publish an exam with 0 questions. Please add questions using the Paper Builder first."
        )

    term_code_val = request.get("term_code")
    if isinstance(term_code_val, str) and term_code_val.strip().upper() in ("", "NONE", "OPTIONAL"):
        term_code_val = None
    counts_toward_result = bool(request.get("counts_toward_result", True))
    xp_reward = int(request.get("xp_reward") or (50 if not counts_toward_result else 0))

    exam = await sb.table("exams").insert({
        "institute_id": institute_id,
        "subject_id": subject_id,
        "subject_name": subject_name or "General",
        "teacher_id": request.get("teacher_id") or user["id"],
        "title": request.get("title"),
        "exam_type": request.get("exam_type", "offline"),
        "exam_mode": request.get("exam_mode", "offline"),
        "exam_category": request.get("exam_category") or request.get("exam_type", "Unit Test"),
        "academic_session": request.get("academic_session", "2026-27"),
        "term_code": term_code_val,
        "counts_toward_result": counts_toward_result,
        "xp_reward": xp_reward,
        "exam_date": exam_date,
        "start_time": start_time,
        "end_time": end_time,
        "duration_minutes": duration_minutes,
        "total_marks": int(request.get("total_marks") or 100),
        "passing_marks": int(request.get("passing_marks") or 33),
        "venue": venue,
        "target_classes": target_classes,
        "applicable_sections": request.get("applicable_sections") or [],
        "status": status_val,
        "instructions": request.get("instructions"),
        "syllabus": request.get("syllabus"),
        "negative_marking": request.get("negative_marking", False),
        "shuffle_questions": request.get("shuffle_questions", True),
        "shuffle_options": request.get("shuffle_options", True),
        "allow_calculator": request.get("allow_calculator", False),
        "camera_required": request.get("camera_required", True),
        "mic_required": request.get("mic_required", True),
        "auto_submit_on_timer": request.get("auto_submit_on_timer", True),
        "passcode": request.get("passcode"),
        "target_students": request.get("target_students"),
        "scope": request.get("scope", "All Students")
    }).aexecute()
    
    return {"success": True, "institute_id": institute_id, "data": {"exam_id": exam.data[0]["id"] if exam.data else None}}


@router.post("/exams/generate-questions")
async def generate_exam_questions(request: dict, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    import os
    api_key = (os.getenv("GOOGLE_API_KEY") or "").strip()
    if not api_key or api_key.startswith("AIza-placeholder"):
        raise HTTPException(status_code=503, detail="AI question generator is not configured (GOOGLE_API_KEY missing)")
    try:
        from langchain_google_genai import ChatGoogleGenerativeAI
        llm = ChatGoogleGenerativeAI(
            model=os.getenv("GEMINI_MODEL", "gemini-2.5-flash-lite"),
            temperature=0.7,
            google_api_key=api_key,
        )
        prompt = f"Generate exam questions:\nSubject: {request.get('subject')}\nTopic: {request.get('topic')}\nMCQ: {request.get('num_mcq', 10)} questions\nSubjective: {request.get('num_subjective', 5)} questions\nDifficulty: {request.get('difficulty', 'medium')}\nFormat as numbered list with answers."
        response = llm.invoke(prompt)
        return {"success": True, "institute_id": institute_id, "data": {"questions": response.content}}
    except Exception as e:
        return {"success": False, "institute_id": institute_id, "data": {"questions": f"Question generation error: {str(e)}"}}



@router.get("/students")
async def teacher_students(class_name: str = "", search: str = "", user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    cached = await get_cached(institute_id, "teacher_students", f"{user['id']}_{class_name}_{search}")
    if cached:
        return cached

    sb = get_supabase()
    is_teacher = user.get("role") == "teacher"
    teacher_classes = []
    
    if is_teacher:
        # Fetch classes assigned to this teacher from timetable
        tt_res = await sb.table("timetable").select("class").eq("institute_id", institute_id).eq("teacher_id", user["id"]).aexecute()
        teacher_classes = list(dict.fromkeys(
            row["class"] for row in (tt_res.data or []) if row.get("class")
        ))
        
        if not teacher_classes:
            # If teacher has no assigned classes, return empty student list
            return {"success": True, "institute_id": institute_id, "data": {"students": []}}
        
    query = sb.table("profiles").select("id, full_name, class, roll_number, phone, email, date_of_birth, father_name, father_phone, avatar_url").eq("institute_id", institute_id).eq("role", "student")
    
    if class_name:
        if is_teacher and class_name not in teacher_classes:
            return {"success": True, "institute_id": institute_id, "data": {"students": []}}
        query = query.eq("class", class_name)
    elif is_teacher:
        query = query.in_("class", teacher_classes)
        
    students = (await query.order("class").order("roll_number").aexecute()).data
    
    # Python-based search filtering (case-insensitive name and roll_number search)
    if search:
        search_lower = search.strip().lower()
        students = [
            s for s in students
            if search_lower in s["full_name"].lower() or (s.get("roll_number") and search_lower in str(s["roll_number"]))
        ]
    
    # Fetch performance stats
    stats_query = sb.table("student_profile_stats").select("student_id, avg_score, attendance_pct, class_rank").eq("institute_id", institute_id)
    if class_name:
        stats_query = stats_query.eq("class", class_name)
    elif is_teacher:
        stats_query = stats_query.in_("class", teacher_classes)
        
    stats_res = await stats_query.aexecute()
    stats_map = {item["student_id"]: item for item in stats_res.data}
    
    # Fetch total students per class for class_total
    totals_query = sb.table("profiles").select("class").eq("institute_id", institute_id).eq("role", "student").in_("class", teacher_classes)
    totals_res = await totals_query.aexecute()
    class_totals = {}
    for p in totals_res.data:
        c = p.get("class")
        if c:
            class_totals[c] = class_totals.get(c, 0) + 1
            
    # Merge stats and counts
    for s in students:
        s_id = s["id"]
        s_stats = stats_map.get(s_id, {})
        s["avg_marks"] = s_stats.get("avg_score", 0.0)
        s["attendance_pct"] = s_stats.get("attendance_pct", 100.0)
        s["class_rank"] = s_stats.get("class_rank", 1)
        s["class_total"] = class_totals.get(s["class"], 0)

    result = {"success": True, "institute_id": institute_id, "data": {"students": students}}
    await set_cached(institute_id, "teacher_students", result, f"{user['id']}_{class_name}_{search}", ttl=300)
    return result


async def _auto_publish_scheduled_exams(sb, institute_id: str):
    from datetime import datetime, timezone
    try:
        now = datetime.now(timezone.utc).isoformat()
        # Update 1: release_time is not null and release_time <= now
        await sb.table("exams")\
            .update({"status": "published"})\
            .eq("institute_id", institute_id)\
            .in_("status", ["scheduled", "ready"])\
            .not_is("release_time", "null")\
            .lte("release_time", now)\
            .aexecute()
            
        # Update 2: release_time is null and start_time is not null and start_time <= now
        await sb.table("exams")\
            .update({"status": "published"})\
            .eq("institute_id", institute_id)\
            .in_("status", ["scheduled", "ready"])\
            .is_("release_time", "null")\
            .not_is("start_time", "null")\
            .lte("start_time", now)\
            .aexecute()
    except Exception as e:
        print(f"Error auto-publishing exams in backend: {e}", flush=True)



@router.get("/exams")
async def teacher_get_exams(
    type: str = None,
    class_name: str = None,
    start_date: str = None,
    end_date: str = None,
    teacher_id: str = None,
    search: str = None,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    await _auto_publish_scheduled_exams(sb, institute_id)
    query = sb.table("exams").select("*").eq("institute_id", institute_id)
    if user.get("role") == "teacher":
        query = query.eq("teacher_id", user["id"])
    elif teacher_id:
        query = query.eq("teacher_id", teacher_id)
    exams_data = (await query.order("created_at", ascending=False).aexecute()).data

    exam_ids = [e["id"] for e in exams_data]
    question_counts = {}
    question_marks_sum = {}
    joined_counts = {}
    completed_counts = {}

    if exam_ids:
        # Get count of questions and sum of marks grouped by exam_id
        q_count_res = await sb.table("exam_questions").select("exam_id, marks").in_("exam_id", exam_ids).aexecute()
        for row in (q_count_res.data or []):
            eid = row.get("exam_id")
            m = float(row.get("marks") or 0.0)
            if eid:
                question_counts[eid] = question_counts.get(eid, 0) + 1
                question_marks_sum[eid] = question_marks_sum.get(eid, 0.0) + m

        # Get count of sessions (joined) grouped by exam_id
        sessions_res = await sb.table("exam_sessions").select("exam_id, student_id").in_("exam_id", exam_ids).aexecute()
        joined_sets = {}
        for row in (sessions_res.data or []):
            eid = row.get("exam_id")
            sid = row.get("student_id")
            if eid and sid:
                joined_sets.setdefault(eid, set()).add(sid)
        for eid, sids in joined_sets.items():
            joined_counts[eid] = len(sids)

        # Get count of submissions (completed) grouped by exam_id
        submissions_res = await sb.table("exam_submissions").select("exam_id, student_id").in_("exam_id", exam_ids).aexecute()
        completed_sets = {}
        for row in (submissions_res.data or []):
            eid = row.get("exam_id")
            sid = row.get("student_id")
            if eid and sid:
                completed_sets.setdefault(eid, set()).add(sid)
        for eid, sids in completed_sets.items():
            completed_counts[eid] = len(sids)

    for e in exams_data:
        subj = e.get("subjects") or {}
        e["subject"] = subj.get("name", "Unknown")

        tc = e.get("target_classes")
        if tc:
            if isinstance(tc, str):
                try:
                    import json
                    tc = json.loads(tc)
                except Exception:
                    pass
            if isinstance(tc, list):
                e["class"] = ", ".join(tc)
            else:
                e["class"] = str(tc)
        else:
            e["class"] = subj.get("class", "Unknown")

        if not e.get("exam_date"):
            e["exam_date"] = e.get("start_time")[:10] if e.get("start_time") else None

        e["duration"] = str(e.get("duration_minutes", 0)) + " mins"
        e["question_count"] = question_counts.get(e["id"], 0)
        e["question_marks_sum"] = int(question_marks_sum.get(e["id"], 0.0))
        e["joined_count"] = joined_counts.get(e["id"], 0)
        e["completed_count"] = completed_counts.get(e["id"], 0)

    if type and type.lower() != 'all':
        exams_data = [
            e for e in exams_data
            if (e.get("exam_type") or "").lower() == type.lower()
            or (e.get("exam_category") or "").lower() == type.lower()
            or (type.lower() == 'term' and (e.get("exam_category") or "").lower() == 'mid term')
            or (type.lower() == 'unit' and (e.get("exam_category") or "").lower() == 'unit test')
            or (type.lower() == 'quiz' and (e.get("exam_category") or "").lower() == 'practice test')
            or (type.lower() == 'final' and (e.get("exam_category") or "").lower() == 'final exam')
        ]

    return {"success": True, "institute_id": institute_id, "data": {"exams": exams_data}}


@router.get("/exams/{exam_id}")
async def teacher_get_exam_details(exam_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    await _auto_publish_scheduled_exams(sb, institute_id)
    exam_res = await sb.table("exams").select("*").eq("id", exam_id).eq("institute_id", institute_id).maybe_single().aexecute()
    exam = exam_res.data
    if not exam:
        raise HTTPException(status_code=404, detail="Exam not found")
        
    # Get question count and marks sum
    q_res = await sb.table("exam_questions").select("marks").eq("exam_id", exam_id).aexecute()
    q_list = q_res.data or []
    exam["question_count"] = len(q_list)
    exam["question_marks_sum"] = int(sum(float(q.get("marks") or 0.0) for q in q_list))
    
    # Get joined count
    sessions_res = await sb.table("exam_sessions").select("student_id").eq("exam_id", exam_id).aexecute()
    joined_students = {row["student_id"] for row in (sessions_res.data or []) if row.get("student_id")}
    exam["joined_count"] = len(joined_students)
    
    # Get completed/submitted count
    submissions_res = await sb.table("exam_submissions").select("student_id").eq("exam_id", exam_id).aexecute()
    completed_students = {row["student_id"] for row in (submissions_res.data or []) if row.get("student_id")}
    exam["completed_count"] = len(completed_students)
    
    # Format target classes
    tc = exam.get("target_classes")
    if tc:
        if isinstance(tc, str):
            try:
                import json
                tc = json.loads(tc)
            except Exception:
                pass
        if isinstance(tc, list):
            exam["class"] = ", ".join(tc)
        else:
            exam["class"] = str(tc)
    else:
        subj = exam.get("subjects") or {}
        exam["class"] = subj.get("class", "Unknown")
        
    if not exam.get("exam_date"):
        exam["exam_date"] = exam.get("start_time")[:10] if exam.get("start_time") else None
        
    exam["duration"] = str(exam.get("duration_minutes", 0)) + " mins"
    subj = exam.get("subjects") or {}
    exam["subject"] = subj.get("name", "Unknown")
    
    return {"success": True, "institute_id": institute_id, "data": exam}


@router.get("/exams/{exam_id}/attendance")
async def teacher_get_exam_attendance(exam_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    # Fetch exam details
    exam_res = await sb.table("exams").select("*").eq("id", exam_id).eq("institute_id", institute_id).maybe_single().aexecute()
    exam = exam_res.data
    if not exam:
        raise HTTPException(status_code=404, detail="Exam not found")
        
    # Parse target classes
    classes = []
    tc = exam.get("target_classes")
    if tc:
        if isinstance(tc, str):
            try:
                import json
                tc_parsed = json.loads(tc)
                if isinstance(tc_parsed, list):
                    classes = tc_parsed
                else:
                    classes = [str(tc_parsed)]
            except Exception:
                classes = [tc]
        elif isinstance(tc, list):
            classes = tc

    # Fetch students in target classes
    students_query = sb.table("profiles").select("id, full_name, roll_number, class").eq("institute_id", institute_id).eq("role", "student")
    if classes:
        students_query = students_query.in_("class", classes)
    students_res = await students_query.aexecute()
    students = students_res.data or []

    # Filter by specific students if scope is Specific Students
    scope = exam.get("scope", "All Students")
    target_students = exam.get("target_students")
    if scope == "Specific Students" and target_students:
        if isinstance(target_students, str):
            try:
                import json
                target_students = json.loads(target_students)
            except Exception:
                pass
        if isinstance(target_students, list):
            target_ids = set(target_students)
            students = [s for s in students if s["id"] in target_ids]

    # Fetch submissions
    submissions_res = await sb.table("exam_submissions").select("id, student_id, status").eq("exam_id", exam_id).aexecute()
    submissions = submissions_res.data or []
    attended_student_ids = {sub["student_id"] for sub in submissions}
    sub_map = {sub["student_id"]: sub for sub in submissions}

    data = []
    for s in students:
        s_id = s["id"]
        sub = sub_map.get(s_id)
        data.append({
            "id": s_id,
            "full_name": s["full_name"],
            "roll_number": s["roll_number"],
            "class": s["class"],
            "present": s_id in attended_student_ids,
            "submission_id": sub["id"] if sub else None,
            "status": sub["status"] if sub else None
        })

    return {"success": True, "institute_id": institute_id, "data": {"students": data}}


@router.post("/exams/{exam_id}/attendance")
async def teacher_save_exam_attendance(exam_id: str, request: dict, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    # Fetch exam details
    exam_res = await sb.table("exams").select("*").eq("id", exam_id).eq("institute_id", institute_id).maybe_single().aexecute()
    exam = exam_res.data
    if not exam:
        raise HTTPException(status_code=404, detail="Exam not found")

    student_ids = request.get("student_ids", [])
    present_set = set(student_ids)

    # Fetch current submissions
    curr_subs_res = await sb.table("exam_submissions").select("id, student_id, status").eq("exam_id", exam_id).aexecute()
    curr_subs = {sub["student_id"]: sub for sub in (curr_subs_res.data or [])}

    to_insert = []
    to_delete = []

    # Find new present students to insert
    for s_id in present_set:
        if s_id not in curr_subs:
            to_insert.append({
                "exam_id": exam_id,
                "student_id": s_id,
                "institute_id": institute_id,
                "status": "submitted",
                "answers": {},
                "score": None,
                "submitted_at": datetime.now(timezone.utc).isoformat()
            })

    # Find marked-absent students to delete
    for s_id, sub in curr_subs.items():
        if s_id not in present_set:
            if sub["status"] == "graded":
                raise HTTPException(status_code=400, detail=f"Cannot mark student absent because their exam is already graded.")
            to_delete.append(sub["id"])

    if to_insert:
        await sb.table("exam_submissions").insert(to_insert).aexecute()
    if to_delete:
        await sb.table("exam_submissions").delete().in_("id", to_delete).aexecute()

    # Award XP for attending offline exam
    try:
        from app.services.supabase_client import award_xp
        for s_id in present_set:
            await award_xp(sb, institute_id, s_id, 15, "attendance", exam_id, f"Attended offline exam: {exam.get('title')}")
    except Exception as e:
        print(f"Error awarding exam attendance XP: {str(e)}", flush=True)

    return {"success": True, "institute_id": institute_id, "message": "Attendance saved successfully"}



# ─── ONLINE EXAMS CRUD ENDPOINTS FOR TEACHERS ───

async def _update_exam_questions_status(sb, exam_id: str):
    # Fetch questions and aggregate marks
    q_res = await sb.table("exam_questions").select("marks").eq("exam_id", exam_id).aexecute()
    q_count = len(q_res.data) if q_res.data else 0
    added_marks = sum(float(q.get("marks") or 0.0) for q in (q_res.data or []))
    
    # Get current exam status and total marks
    exam_res = await sb.table("exams").select("status, total_marks").eq("id", exam_id).maybe_single().aexecute()
    if exam_res.data:
        current_status = exam_res.data.get("status")
        total_marks = float(exam_res.data.get("total_marks") or 100)
        
        # Determine target status
        if q_count == 0:
            target_status = 'new'
        elif added_marks == total_marks:
            target_status = 'ready'
        else:
            target_status = 'in_progress'
            
        # Only auto-transition if status is in new, draft, in_progress, ready
        if current_status in ('new', 'draft', 'in_progress', 'ready'):
            if current_status != target_status:
                await sb.table("exams").update({"status": target_status}).eq("id", exam_id).aexecute()

@router.get("/exams/{exam_id}/questions")
async def teacher_get_exam_questions(exam_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    res = await sb.table("exam_questions").select("*").eq("exam_id", exam_id).order("order_number").aexecute()
    return {"success": True, "institute_id": institute_id, "data": {"questions": res.data}}


@router.post("/exams/{exam_id}/questions")
async def teacher_add_exam_question(exam_id: str, request: dict, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    if not (request.get("question_text") or "").strip():
        raise HTTPException(status_code=422, detail="question_text is required")
    sb = get_supabase()
    exam_chk = await sb.table("exams").select("id").eq("id", exam_id).eq("institute_id", institute_id).limit(1).maybe_single().aexecute()
    if not exam_chk or not exam_chk.data:
        raise HTTPException(status_code=404, detail="Examination not found")
    # Fetch current max order_number
    questions = (await sb.table("exam_questions").select("order_number").eq("exam_id", exam_id).aexecute()).data
    next_order = max([q.get("order_number", 0) for q in questions] + [0]) + 1
    
    new_q = {
        "exam_id": exam_id,
        "question_text": request.get("question_text"),
        "question_type": _normalize_question_type(request.get("question_type")),
        "options": request.get("options"),
        "correct_answer": request.get("correct_answer"),
        "marks": request.get("marks", 1),
        "order_number": request.get("order_number", next_order),
    }
    res = await sb.table("exam_questions").insert(new_q).aexecute()
    await _update_exam_questions_status(sb, exam_id)
    return {"success": True, "institute_id": institute_id, "data": res.data[0]}


@router.put("/exams/{exam_id}/questions/{question_id}")
async def teacher_update_exam_question(exam_id: str, question_id: str, request: dict, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    allowed = {"question_text", "question_type", "options", "correct_answer", "marks", "order_number"}
    updates = {k: v for k, v in request.items() if k in allowed}
    if "question_type" in updates:
        updates["question_type"] = _normalize_question_type(updates["question_type"])
    res = await sb.table("exam_questions").update(updates).eq("id", question_id).eq("exam_id", exam_id).aexecute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Question not found")
    await _update_exam_questions_status(sb, exam_id)
    return {"success": True, "institute_id": institute_id, "data": res.data[0]}


@router.delete("/exams/{exam_id}/questions/{question_id}")
async def teacher_delete_exam_question(exam_id: str, question_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    await sb.table("exam_questions").delete().eq("id", question_id).eq("exam_id", exam_id).aexecute()
    await _update_exam_questions_status(sb, exam_id)
    return {"success": True, "institute_id": institute_id, "message": "Question deleted"}


@router.get("/exams/{exam_id}/submissions")
async def teacher_get_exam_submissions(exam_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    res = await sb.table("exam_submissions").select("*, profiles!student_id(full_name, roll_number, class)").eq("exam_id", exam_id).order("score", ascending=False).aexecute()
    return {"success": True, "institute_id": institute_id, "data": {"submissions": res.data}}


@router.post("/exams/{exam_id}/submissions/{submission_id}/grade")
async def teacher_grade_exam_submission(exam_id: str, submission_id: str, request: dict, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    score = request.get("score")
    remarks = request.get("remarks", "")
    answers = request.get("answers")
    
    # Fetch exam to get total_marks and passing_marks for grade calculation
    exam_res = await sb.table("exams").select("total_marks, passing_marks").eq("id", exam_id).maybe_single().aexecute()
    exam_data = exam_res.data or {}
    total_marks = float(exam_data.get("total_marks") or 100)
    passing_marks = float(exam_data.get("passing_marks") or (total_marks * 0.4))

    # Validate overall score
    if score is not None:
        score_val = float(score)
        if score_val > total_marks:
            raise HTTPException(status_code=400, detail=f"Total score ({score_val}) cannot exceed exam total marks ({total_marks})")
        if score_val < 0:
            raise HTTPException(status_code=400, detail="Total score cannot be negative")

    # Fetch exam questions to validate individual question marks limits
    questions_res = await sb.table("exam_questions").select("id, marks").eq("exam_id", exam_id).aexecute()
    questions = questions_res.data or []
    question_max_marks = {q["id"]: float(q.get("marks") or 0.0) for q in questions}

    # Validate individual subjective question marks if answers is provided
    if answers:
        for q_id, q_ans in answers.items():
            if isinstance(q_ans, dict) and "awarded_marks" in q_ans:
                awarded = float(q_ans["awarded_marks"])
                max_marks = question_max_marks.get(q_id)
                if max_marks is not None and awarded > max_marks:
                    raise HTTPException(
                        status_code=400, 
                        detail=f"Awarded marks ({awarded}) exceed maximum allowed marks ({max_marks}) for question {q_id}"
                    )
                if awarded < 0:
                    raise HTTPException(
                        status_code=400,
                        detail=f"Awarded marks ({awarded}) cannot be negative for question {q_id}"
                    )

    is_pass = (score is not None and float(score) >= passing_marks)
    pct = (float(score) / total_marks * 100) if score is not None else 0
    if pct >= 90: grade_letter = "A+"
    elif pct >= 80: grade_letter = "A"
    elif pct >= 70: grade_letter = "B+"
    elif pct >= 60: grade_letter = "B"
    elif pct >= 50: grade_letter = "C"
    elif pct >= 40: grade_letter = "D"
    else: grade_letter = "F"
    
    update_data = {
        "score": score,
        "remarks": remarks,
        "status": "graded",
        "graded_at": datetime.now(timezone.utc).isoformat(),
        "grade_letter": grade_letter,
        "is_pass": is_pass,
    }
    if answers is not None:
        update_data["answers"] = answers

    res = await sb.table("exam_submissions").update(update_data).eq("id", submission_id).eq("exam_id", exam_id).aexecute()

    # Award XP dynamically based on exam score & teacher evaluation
    if score is not None:
        try:
            sub_res = await sb.table("exam_submissions").select("student_id").eq("id", submission_id).maybe_single().aexecute()
            sub_data = sub_res.data or {}
            student_id = sub_data.get("student_id")
            if student_id:
                from app.services.xp_engine import award_xp_event
                from app.services.supabase_client import check_and_award_achievements
                ratio = float(score) / (total_marks or 100.0)
                await award_xp_event(
                    institute_id=institute_id,
                    recipient_id=student_id,
                    amount=None,
                    source_type="exam",
                    source_id=submission_id,
                    description=f"Exam graded: {score}/{total_marks} marks",
                    rule_code="STU_EXAM_GRADED",
                    percentage_ratio=ratio,
                    idempotency_key=f"exam_grade:{submission_id}",
                    awarded_by=user.get("id"),
                )
                await award_xp_event(
                    institute_id=institute_id,
                    recipient_id=user["id"],
                    amount=None,
                    source_type="teacher_evaluation",
                    source_id=submission_id,
                    description=f"Evaluated exam submission",
                    rule_code="TCH_EXAM_EVALUATION",
                    idempotency_key=f"tch_exam_eval:{submission_id}",
                    awarded_by=user.get("id"),
                )
                await check_and_award_achievements(sb, institute_id, student_id, "exam")
        except Exception as e:
            print(f"Error awarding exam XP: {str(e)}", flush=True)

    return {"success": True, "institute_id": institute_id, "data": res.data[0] if res.data else {}}


@router.get("/exams/{exam_id}/pdf")
async def teacher_download_exam_pdf(
    exam_id: str,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    # 1. Fetch exam details
    exam_res = await sb.table("exams").select("*").eq("id", exam_id).eq("institute_id", institute_id).maybe_single().aexecute()
    exam = exam_res.data
    if not exam:
        raise HTTPException(status_code=404, detail="Exam not found")
        
    subject_name = exam.get("subject_name") or (exam.get("subjects") or {}).get("name") or "General"
    
    # 2. Fetch all questions
    q_res = await sb.table("exam_questions").select("*").eq("exam_id", exam_id).order("order_number").aexecute()
    questions = q_res.data or []
    
    # 3. Generate PDF using reportlab
    from io import BytesIO
    from reportlab.lib.pagesizes import letter
    from reportlab.lib import colors
    from reportlab.lib.enums import TA_CENTER, TA_LEFT, TA_RIGHT, TA_JUSTIFY
    from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
    from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle, HRFlowable
    from reportlab.lib.units import inch
    from fastapi.responses import StreamingResponse
    import json
    
    buffer = BytesIO()
    doc = SimpleDocTemplate(
        buffer,
        pagesize=letter,
        rightMargin=36,
        leftMargin=36,
        topMargin=36,
        bottomMargin=36
    )
    
    # Theme color definitions
    C_BRAND = colors.HexColor("#4F46E5") # Indigo
    C_BORDER = colors.HexColor("#E2E8F0")
    C_TEXT = colors.HexColor("#1E293B")
    C_DARK = colors.HexColor("#0F172A")
    
    styles = getSampleStyleSheet()
    
    title_style = ParagraphStyle(
        'ExamTitle', parent=styles['Normal'],
        fontSize=16, leading=20, fontName='Helvetica-Bold',
        textColor=C_DARK, alignment=TA_CENTER, spaceAfter=4
    )
    subtitle_style = ParagraphStyle(
        'ExamSubtitle', parent=styles['Normal'],
        fontSize=10, leading=12, fontName='Helvetica-Bold',
        textColor=colors.HexColor("#64748B"), alignment=TA_CENTER, spaceAfter=15
    )
    section_title = ParagraphStyle(
        'SectionTitle', parent=styles['Normal'],
        fontSize=11, leading=14, fontName='Helvetica-Bold',
        textColor=C_DARK, spaceBefore=12, spaceAfter=6
    )
    body_style = ParagraphStyle(
        'BodyTextCustom', parent=styles['Normal'],
        fontSize=9.5, leading=13, fontName='Helvetica',
        textColor=C_TEXT
    )
    body_bold = ParagraphStyle(
        'BodyTextBold', parent=styles['Normal'],
        fontSize=9.5, leading=13, fontName='Helvetica-Bold',
        textColor=C_DARK
    )
    body_right_bold = ParagraphStyle(
        'BodyTextRightBold', parent=styles['Normal'],
        fontSize=9.5, leading=13, fontName='Helvetica-Bold',
        textColor=C_DARK, alignment=TA_RIGHT
    )
    instruction_style = ParagraphStyle(
        'InstructionText', parent=styles['Normal'],
        fontSize=8.5, leading=12, fontName='Helvetica-Oblique',
        textColor=colors.HexColor("#475569")
    )
    
    story = []
    
    # Header block
    institute_name = "EDUSHAMIIT ACADEMY"
    story.append(Paragraph(institute_name.upper(), title_style))
    story.append(Paragraph(exam.get("title", "EXAMINATION PAPER").upper(), subtitle_style))
    story.append(HRFlowable(width='100%', thickness=1.5, color=C_BRAND, spaceAfter=12))
    
    # Target Class text
    tc_list = exam.get("target_classes") or []
    if isinstance(tc_list, str):
        try:
            tc_list = json.loads(tc_list)
        except Exception:
            pass
    class_str = ", ".join(tc_list) if isinstance(tc_list, list) else str(tc_list)
    if not class_str:
        class_str = "All Classes"
        
    duration_minutes = exam.get("duration_minutes") or 90
    duration_str = f"{duration_minutes} Minutes"
    
    total_marks = exam.get("total_marks") or 100
    
    # Exam info table (Class, Subject, Duration, Max Marks)
    exam_info = [
        [
            Paragraph("<b>Subject:</b>", body_style), Paragraph(subject_name, body_bold),
            Paragraph("<b>Maximum Marks:</b>", body_style), Paragraph(f"{total_marks} Marks", body_bold)
        ],
        [
            Paragraph("<b>Class:</b>", body_style), Paragraph(class_str, body_bold),
            Paragraph("<b>Duration:</b>", body_style), Paragraph(duration_str, body_bold)
        ]
    ]
    
    info_table = Table(exam_info, colWidths=[1.2*inch, 2.45*inch, 1.35*inch, 2.5*inch])
    info_table.setStyle(TableStyle([
        ('ALIGN', (0, 0), (-1, -1), 'LEFT'),
        ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 4),
        ('TOPPADDING', (0, 0), (-1, -1), 4),
        ('LEFTPADDING', (0, 0), (-1, -1), 0),
        ('RIGHTPADDING', (0, 0), (-1, -1), 0),
    ]))
    story.append(info_table)
    story.append(Spacer(1, 6))
    story.append(HRFlowable(width='100%', thickness=0.5, color=C_BORDER, spaceAfter=10))
    
    # Student metadata inputs header block (Name, Roll Number, Signature)
    student_meta = [
        [
            Paragraph("<b>Candidate Name:</b> __________________________________", body_style),
            Paragraph("<b>Roll Number:</b> _______________", body_style)
        ],
        [
            Paragraph("<b>Date of Exam:</b> __________________________________", body_style),
            Paragraph("<b>Signature:</b> _______________", body_style)
        ]
    ]
    meta_table = Table(student_meta, colWidths=[4.8*inch, 2.7*inch])
    meta_table.setStyle(TableStyle([
        ('ALIGN', (0, 0), (-1, -1), 'LEFT'),
        ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 6),
        ('TOPPADDING', (0, 0), (-1, -1), 6),
        ('LEFTPADDING', (0, 0), (-1, -1), 0),
        ('RIGHTPADDING', (0, 0), (-1, -1), 0),
    ]))
    story.append(meta_table)
    story.append(Spacer(1, 4))
    story.append(HRFlowable(width='100%', thickness=1, color=C_BRAND, spaceAfter=12))
    
    # Instructions Section
    story.append(Paragraph("Instructions to Candidates:", section_title))
    instructions = [
        "1. Write your name and roll number clearly in the spaces provided above.",
        "2. All questions are compulsory. Check that this paper contains all listed questions.",
        "3. Read each question carefully before attempting it.",
        f"4. Calculators are {'ALLOWED' if exam.get('allow_calculator') else 'NOT ALLOWED'} for this examination."
    ]
    for ins in instructions:
        story.append(Paragraph(ins, instruction_style))
        story.append(Spacer(1, 2))
    story.append(Spacer(1, 8))
    story.append(HRFlowable(width='100%', thickness=0.5, color=C_BORDER, spaceAfter=15))
    
    # Questions List
    story.append(Paragraph("QUESTIONS", section_title))
    story.append(Spacer(1, 6))
    
    for idx, q in enumerate(questions):
        q_text = q.get("question_text", "")
        q_marks = q.get("marks", 1)
        q_type = (q.get("question_type") or "mcq").lower()
        
        # Format the question header with marks
        q_title = f"<b>Q{idx + 1}.</b> {q_text}"
        q_marks_str = f"[Weight: {q_marks} Marks]"
        
        # We can put question title and marks in a table to align marks to the right
        q_header = [
            [Paragraph(q_title, body_bold), Paragraph(q_marks_str, body_right_bold)]
        ]
        q_table = Table(q_header, colWidths=[6.3*inch, 1.2*inch])
        q_table.setStyle(TableStyle([
            ('ALIGN', (0, 0), (0, 0), 'LEFT'),
            ('ALIGN', (1, 0), (1, 0), 'RIGHT'),
            ('VALIGN', (0, 0), (-1, -1), 'TOP'),
            ('LEFTPADDING', (0, 0), (-1, -1), 0),
            ('RIGHTPADDING', (0, 0), (-1, -1), 0),
            ('BOTTOMPADDING', (0, 0), (-1, -1), 4),
            ('TOPPADDING', (0, 0), (-1, -1), 4),
        ]))
        story.append(q_table)
        
        # Parse options for MCQ / Multi-select
        options_raw = q.get("options")
        options = []
        if isinstance(options_raw, list):
            options = [str(o) for o in options_raw]
        elif isinstance(options_raw, str) and options_raw.strip():
            try:
                options = json.loads(options_raw)
            except Exception:
                pass
                
        if options and q_type in ("mcq", "multi_correct", "single_select", "multi_select"):
            # Render choices A, B, C, D
            opt_table_data = []
            for o_idx, opt in enumerate(options):
                prefix = f"({chr(65 + o_idx)})"
                opt_table_data.append([
                    Paragraph(f"<b>{prefix}</b> {opt}", body_style)
                ])
            opt_table = Table(opt_table_data, colWidths=[7.5*inch])
            opt_table.setStyle(TableStyle([
                ('ALIGN', (0, 0), (-1, -1), 'LEFT'),
                ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
                ('LEFTPADDING', (0, 0), (-1, -1), 18),
                ('BOTTOMPADDING', (0, 0), (-1, -1), 3),
                ('TOPPADDING', (0, 0), (-1, -1), 3),
            ]))
            story.append(opt_table)
        elif q_type in ("short_answer", "long_answer", "subjective"):
            # Leave some writing lines/space
            space_height = 45 if q_type == "short_answer" else 90
            story.append(Spacer(1, space_height))
            
        story.append(Spacer(1, 10))
        story.append(HRFlowable(width='100%', thickness=0.3, color=C_BORDER, spaceAfter=10))
        
    doc.build(story)
    buffer.seek(0)
    
    clean_title = exam.get("title", "Exam").replace(" ", "_")
    filename = f"QuestionPaper_{clean_title}.pdf"
    
    return StreamingResponse(
        buffer,
        media_type="application/pdf",
        headers={
            "Content-Disposition": f"attachment; filename={filename}"
        }
    )


@router.get("/exams/{exam_id}/analytics")
async def teacher_get_exam_analytics(exam_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    """
    Returns real analytics for a completed/graded exam:
    - Participation stats (assigned, submitted, graded)
    - Score distribution (bins of 10%)
    - Per-question accuracy (% of students who got it right)
    - Top 5 performers, bottom 5 performers
    - Grade distribution (A+, A, B+, B, C, D, F)
    - Average, highest, lowest scores
    - Pass rate
    """
    sb = get_supabase()

    # Fetch exam details
    exam_res = await sb.table("exams").select("title, total_marks, passing_marks, target_classes, results_published_at").eq("id", exam_id).maybe_single().aexecute()
    exam_data = exam_res.data or {}
    total_marks = exam_data.get("total_marks") or 100
    passing_marks = float(exam_data.get("passing_marks") or (total_marks * 0.4))

    # Fetch all graded submissions
    subs_res = await sb.table("exam_submissions").select(
        "id, student_id, score, status, grade_letter, is_pass, answers, profiles!student_id(full_name, roll_number)"
    ).eq("exam_id", exam_id).aexecute()
    all_submissions = subs_res.data or []
    graded = [s for s in all_submissions if s.get("status") == "graded" or s.get("score") is not None]
    submitted = [s for s in all_submissions if s.get("status") in ("submitted", "graded")]

    # Fetch questions for per-question accuracy
    q_res = await sb.table("exam_questions").select("id, question_text, question_type, options, correct_answer, marks, order_number").eq("exam_id", exam_id).order("order_number").aexecute()
    questions = q_res.data or []

    # Score stats
    scores = [float(s["score"]) for s in graded if s.get("score") is not None]
    avg_score = round(sum(scores) / len(scores), 2) if scores else 0
    highest_score = round(max(scores), 2) if scores else 0
    lowest_score = round(min(scores), 2) if scores else 0
    pass_count = sum(1 for s in graded if s.get("is_pass") or (s.get("score") is not None and float(s["score"]) >= passing_marks))
    pass_rate = round(pass_count / len(graded) * 100, 1) if graded else 0

    # Score distribution (bins: 0-10, 10-20, ..., 90-100)
    bins = {f"{i*10}-{(i+1)*10}%": 0 for i in range(10)}
    for score in scores:
        pct = (score / total_marks) * 100
        bin_idx = min(int(pct // 10), 9)
        key = f"{bin_idx*10}-{(bin_idx+1)*10}%"
        bins[key] = bins.get(key, 0) + 1

    # Grade distribution
    grade_dist = {"A+": 0, "A": 0, "B+": 0, "B": 0, "C": 0, "D": 0, "F": 0}
    for s in graded:
        pct = (float(s["score"]) / total_marks * 100) if s.get("score") is not None else 0
        if pct >= 90: grade_dist["A+"] += 1
        elif pct >= 80: grade_dist["A"] += 1
        elif pct >= 70: grade_dist["B+"] += 1
        elif pct >= 60: grade_dist["B"] += 1
        elif pct >= 50: grade_dist["C"] += 1
        elif pct >= 40: grade_dist["D"] += 1
        else: grade_dist["F"] += 1

    # Per-question accuracy (for MCQ, numerical, fill_in_the_blank, assertion_reason)
    question_stats = []
    for q in questions:
        q_id = q["id"]
        correct_answer = q.get("correct_answer")
        q_type = q.get("question_type", "mcq")
        if q_type == "subjective":
            question_stats.append({
                "id": q_id,
                "text": q["question_text"][:80] + "..." if len(q.get("question_text", "")) > 80 else q.get("question_text", ""),
                "type": q_type,
                "marks": q.get("marks", 0),
                "accuracy": None,
                "attempts": len(submitted),
            })
            continue
        attempts = 0
        correct = 0
        for s in submitted:
            answers = s.get("answers") or {}
            student_ans = answers.get(q_id) or answers.get(str(q_id))
            if student_ans is not None:
                attempts += 1
                if correct_answer:
                    if q_type == "single_select" or q_type == "mcq":
                        match = False
                        sa = str(student_ans).strip().upper()
                        co = str(correct_answer).strip().upper()
                        if sa == co:
                            match = True
                        elif len(co) == 1 and 'A' <= co <= 'Z' and q.get("options") and isinstance(q["options"], list):
                            idx = ord(co) - ord('A')
                            if 0 <= idx < len(q["options"]):
                                opt_val = str(q["options"][idx]).strip().upper()
                                if sa == opt_val:
                                    match = True
                        elif len(sa) == 1 and 'A' <= sa <= 'Z' and q.get("options") and isinstance(q["options"], list):
                            idx = ord(sa) - ord('A')
                            if 0 <= idx < len(q["options"]):
                                opt_val = str(q["options"][idx]).strip().upper()
                                if co == opt_val:
                                    match = True
                        if match:
                            correct += 1
                    elif q_type == "multi_select" or q_type == "multi_correct":
                        def normalize_to_text(val_str):
                            vals = [v.strip().upper() for v in str(val_str).split(",") if v.strip()]
                            normalized = set()
                            for v in vals:
                                if len(v) == 1 and 'A' <= v <= 'Z' and q.get("options") and isinstance(q["options"], list):
                                    idx = ord(v) - ord('A')
                                    if 0 <= idx < len(q["options"]):
                                        normalized.add(str(q["options"][idx]).strip().upper())
                                        continue
                                normalized.add(v)
                            return normalized
                        norm_student = normalize_to_text(student_ans)
                        norm_correct = normalize_to_text(correct_answer)
                        if norm_student == norm_correct and len(norm_correct) > 0:
                            correct += 1
                    else:
                        if str(student_ans).strip().lower() == str(correct_answer).strip().lower():
                            correct += 1
        accuracy = round(correct / attempts * 100, 1) if attempts > 0 else 0
        question_stats.append({
            "id": q_id,
            "text": q["question_text"][:80] + "..." if len(q.get("question_text", "")) > 80 else q.get("question_text", ""),
            "type": q_type,
            "marks": q.get("marks", 0),
            "accuracy": accuracy,
            "attempts": attempts,
            "correct": correct,
        })

    # Top 5 and bottom 5 performers
    sorted_graded = sorted(graded, key=lambda s: float(s.get("score") or 0), reverse=True)
    def fmt_student(s):
        prof = s.get("profiles") or {}
        return {
            "name": prof.get("full_name", "Student"),
            "roll": prof.get("roll_number", ""),
            "score": float(s.get("score") or 0),
            "percentage": round(float(s.get("score") or 0) / total_marks * 100, 1),
            "grade": s.get("grade_letter", ""),
            "is_pass": s.get("is_pass", False),
        }
    top_performers = [fmt_student(s) for s in sorted_graded[:5]]
    bottom_performers = [fmt_student(s) for s in sorted_graded[-5:] if sorted_graded] if len(sorted_graded) > 5 else []

    return {
        "success": True,
        "data": {
            "exam": exam_data,
            "total_marks": total_marks,
            "passing_marks": passing_marks,
            "results_published": exam_data.get("results_published_at") is not None,
            "stats": {
                "total_submissions": len(all_submissions),
                "submitted": len(submitted),
                "graded": len(graded),
                "avg_score": avg_score,
                "highest_score": highest_score,
                "lowest_score": lowest_score,
                "pass_count": pass_count,
                "pass_rate": pass_rate,
            },
            "score_distribution": bins,
            "grade_distribution": grade_dist,
            "question_stats": question_stats,
            "top_performers": top_performers,
            "bottom_performers": bottom_performers,
        }
    }


@router.post("/exams/{exam_id}/results/publish")
async def teacher_publish_exam_results(exam_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    """
    Publish exam results:
    1. Compute and store class_rank for all graded submissions
    2. Update exam with results_published_at timestamp
    3. Update exam status to 'completed'
    """
    sb = get_supabase()

    # Fetch all graded submissions ordered by score desc
    subs_res = await sb.table("exam_submissions").select(
        "id, student_id, score, grade_letter, is_pass"
    ).eq("exam_id", exam_id).in_("status", ["graded", "submitted"]).aexecute()
    submissions = subs_res.data or []

    # Get exam info for grade calculations
    exam_res = await sb.table("exams").select("total_marks, passing_marks").eq("id", exam_id).maybe_single().aexecute()
    exam_data = exam_res.data or {}
    total_marks = float(exam_data.get("total_marks") or 100)
    passing_marks = float(exam_data.get("passing_marks") or (total_marks * 0.4))

    # Sort by score descending and assign class ranks
    graded = sorted(
        [s for s in submissions if s.get("score") is not None],
        key=lambda s: float(s["score"]),
        reverse=True
    )

    for rank, sub in enumerate(graded, start=1):
        score = float(sub["score"])
        pct = (score / total_marks) * 100
        is_pass = score >= passing_marks
        if pct >= 90: grade_letter = "A+"
        elif pct >= 80: grade_letter = "A"
        elif pct >= 70: grade_letter = "B+"
        elif pct >= 60: grade_letter = "B"
        elif pct >= 50: grade_letter = "C"
        elif pct >= 40: grade_letter = "D"
        else: grade_letter = "F"

        await sb.table("exam_submissions").update({
            "class_rank": rank,
            "is_pass": is_pass,
            "grade_letter": grade_letter,
            "status": "graded",
        }).eq("id", sub["id"]).aexecute()

    # Mark exam as results published and status completed
    now_ts = datetime.now(timezone.utc).isoformat()
    await sb.table("exams").update({
        "results_published_at": now_ts,
        "status": "completed",
    }).eq("id", exam_id).aexecute()

    try:
        from app.services.notification_hub import emit_batch_notifications
        student_ids = [str(s["student_id"]) for s in graded if s.get("student_id")]
        ex_title = exam_data.get("title") or "Examination"
        await emit_batch_notifications(
            user_ids=student_ids,
            title=f"Exam Results Published: {ex_title}",
            message=f"Results and class ranks for '{ex_title}' are now available.",
            notif_type="result_published",
            category="Examinations",
            priority="high",
            institute_id=institute_id,
            reference_id=exam_id,
            reference_type="exam_result",
            action_url=f"/student/exams/result/{exam_id}",
            portal_scope="student",
            actor_id=str(user.get("id") or "") or None,
            actor_name=user.get("full_name") or user.get("email"),
        )
    except Exception:
        pass

    return {
        "success": True,
        "message": f"Results published for {len(graded)} students",
        "published_at": now_ts,
    }


@router.get("/exams/{exam_id}/sessions")
async def teacher_get_exam_sessions(exam_id: str, user=Depends(require_exam_access), institute_id=Depends(require_institute_id)):
    sb = get_supabase()
    res = await sb.table("exam_sessions").select("*, profiles!student_id(full_name, roll_number)").eq("exam_id", exam_id).aexecute()
    return {"success": True, "institute_id": institute_id, "data": {"sessions": res.data}}


@router.post("/exams/{exam_id}/sessions/{session_id}/action")
async def teacher_proctor_action(
    exam_id: str,
    session_id: str,
    request: dict,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    action = request.get("action") # warn, pause, resume, extend, submit, suspend
    extra_minutes = request.get("extra_minutes", 0)
    message = request.get("message", "")
    
    sess_res = await sb.table("exam_sessions").select("*").eq("id", session_id).eq("exam_id", exam_id).maybe_single().aexecute()
    sess = sess_res.data
    if not sess:
        raise HTTPException(status_code=404, detail="Proctor session not found")
        
    update_data = {}
    current_logs = sess.get("proctor_logs") or []
    if not isinstance(current_logs, list):
        current_logs = []
    
    now_time = datetime.now(timezone.utc).strftime("%H:%M:%S")

    if action == "warn":
        current_warnings = sess.get("warnings_count", 0) or 0
        update_data["warnings_count"] = current_warnings + 1
        msg = message or f"Warning issued by proctor (Count: {current_warnings + 1})"
        update_data["teacher_message"] = msg
        current_logs.append({"time": now_time, "event": f"Teacher Warning: {msg}", "severity": "warning"})
    elif action == "pause":
        update_data["is_paused"] = True
        msg = message or "Your exam has been paused by the proctor."
        update_data["teacher_message"] = msg
        current_logs.append({
            "time": now_time,
            "event": "Exam session paused by proctor",
            "severity": "info",
            "paused_at_iso": datetime.now(timezone.utc).isoformat()
        })
    elif action == "resume":
        update_data["is_paused"] = False
        update_data["teacher_message"] = None
        
        # Shift started_at forward by pause duration
        paused_at_iso = None
        for log in reversed(current_logs):
            if log.get("event") == "Exam session paused by proctor" and "paused_at_iso" in log:
                paused_at_iso = log["paused_at_iso"]
                break
        if paused_at_iso:
            try:
                from dateutil.parser import parse
                paused_at = parse(paused_at_iso)
                pause_duration = datetime.now(timezone.utc) - paused_at
                started_at_str = sess.get("started_at")
                if started_at_str:
                    started_at = parse(started_at_str)
                    new_started_at = started_at + pause_duration
                    update_data["started_at"] = new_started_at.isoformat()
            except Exception:
                pass
                
        current_logs.append({
            "time": now_time,
            "event": "Exam session resumed by proctor",
            "severity": "info",
            "resumed_at_iso": datetime.now(timezone.utc).isoformat()
        })
    elif action == "extend":
        current_extra = sess.get("extra_minutes", 0) or 0
        update_data["extra_minutes"] = current_extra + extra_minutes
        current_logs.append({"time": now_time, "event": f"Extra {extra_minutes} minutes added by proctor", "severity": "info"})
    elif action == "submit":
        update_data["status"] = "completed"
        update_data["ended_at"] = datetime.now(timezone.utc).isoformat()
        current_logs.append({"time": now_time, "event": "Exam force-submitted by proctor", "severity": "info"})
    elif action == "suspend":
        update_data["status"] = "suspended"
        update_data["ended_at"] = datetime.now(timezone.utc).isoformat()
        current_logs.append({"time": now_time, "event": "Student suspended from exam by proctor", "severity": "error"})
    elif action == "force_camera":
        camera_active = request.get("camera_active", True)
        update_data["camera_active"] = camera_active
        current_logs.append({
            "time": now_time,
            "event": f"Proctor forced camera {'ON' if camera_active else 'OFF'}",
            "severity": "info"
        })
    elif action == "force_mic":
        mic_active = request.get("mic_active", True)
        update_data["mic_active"] = mic_active
        current_logs.append({
            "time": now_time,
            "event": f"Proctor forced microphone {'ON' if mic_active else 'OFF'}",
            "severity": "info"
        })
    elif action == "reopen":
        update_data["status"] = "active"
        update_data["warnings_count"] = 0
        update_data["ended_at"] = None
        update_data["teacher_message"] = None
        
        # Adjust started_at to preserve the student's active exam duration spent so far
        started_at_str = sess.get("started_at")
        ended_at_str = sess.get("ended_at")
        if started_at_str and ended_at_str:
            try:
                from dateutil.parser import parse
                started_at = parse(started_at_str)
                ended_at = parse(ended_at_str)
                duration_spent = ended_at - started_at
                new_started_at = datetime.now(timezone.utc) - duration_spent
                update_data["started_at"] = new_started_at.isoformat()
            except Exception:
                update_data["started_at"] = datetime.now(timezone.utc).isoformat()
        else:
            update_data["started_at"] = datetime.now(timezone.utc).isoformat()

        current_logs.append({"time": now_time, "event": "Exam session reopened by proctor. Warning count reset.", "severity": "info"})
        # Update submission status to active so student can rejoin and resume saving answers
        await sb.table("exam_submissions").update({"status": "active"}).eq("exam_id", exam_id).eq("student_id", sess["student_id"]).aexecute()
    else:
        raise HTTPException(status_code=400, detail=f"Unsupported action: {action}")
        
    update_data["proctor_logs"] = current_logs
    
    res = await sb.table("exam_sessions").update(update_data).eq("id", session_id).aexecute()

    # Instant WebSocket broadcast to candidate device
    try:
        from app.services.exam_monitoring_ws import exam_monitoring_ws_manager
        cand_id = str(sess.get("student_id") or "")
        actor_name = user.get("full_name") or user.get("email") or "Invigilator"
        cmd_map = {
            "warn": "warn",
            "pause": "pause",
            "resume": "resume",
            "extend": "extend_time",
            "submit": "force_submit",
            "suspend": "terminate",
            "force_camera": "enable_cam" if request.get("camera_active", True) else "force_disable_cam",
            "force_mic": "unmute_mic" if request.get("mic_active", True) else "force_mute_mic",
            "reopen": "reopen",
        }
        cmd = cmd_map.get(action, action)
        if cand_id:
            await exam_monitoring_ws_manager.broadcast(
                exam_id=exam_id,
                event="invigilator_command",
                audience="candidates",
                target_candidate_ids=[cand_id],
                data={
                    "command": cmd,
                    "action_type": cmd,
                    "message": message or update_data.get("teacher_message") or "",
                    "reason": message or update_data.get("teacher_message") or "",
                    "minutes": extra_minutes,
                    "warnings_count": update_data.get("warnings_count", sess.get("warnings_count", 0)),
                    "is_paused": update_data.get("is_paused", sess.get("is_paused", False)),
                    "actor_name": actor_name,
                }
            )
            from app.services.realtime_bus import publish_user_event
            sig_map = {
                "force_camera": ("force_camera", {"enabled": bool(request.get("camera_active", True))}),
                "force_mic": ("force_mic", {"enabled": bool(request.get("mic_active", True))}),
                "connect_request": ("connect_request", {}),
                "disconnect_request": ("disconnect_request", {}),
            }
            if action in sig_map:
                sig_evt, sig_extra = sig_map[action]
                await publish_user_event(
                    [cand_id],
                    f"exam.proctor_signal.{sig_evt}",
                    {"session_id": str(session_id), "exam_id": str(exam_id), **sig_extra},
                )
    except Exception as ws_err:
        print("Error broadcasting ws in teacher_proctor_action:", ws_err, flush=True)

    return {"success": True, "data": res.data[0] if res.data else {}}


@router.put("/exams/{exam_id}")
async def teacher_update_exam(
    exam_id: str,
    request: dict,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id),
):
    print("Incoming update_exam payload:", request)
    sb = get_supabase()
    # verify teacher owns this exam or it is in the same institute
    check_exam = await sb.table("exams").select("*").eq("id", exam_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not check_exam.data:
        raise HTTPException(status_code=404, detail="Exam not found")
    if check_exam.data.get("teacher_id") != user["id"] and user.get("role") == "teacher":
        raise HTTPException(status_code=403, detail="You do not have permission to modify this exam")

    allowed = {
        "title", "exam_type", "exam_category", "exam_date", "start_time", "end_time",
        "duration_minutes", "total_marks", "passing_marks", "venue", "target_classes",
        "applicable_sections", "status", "instructions", "syllabus", "subject_id", "subject_name",
        "academic_session", "term_code", "counts_toward_result", "xp_reward",
        "exam_mode", "exam_purpose", "exam_code",
        "negative_marking", "shuffle_questions", "shuffle_options", "allow_calculator",
        "camera_required", "mic_required", "auto_submit_on_timer",
        "passcode", "target_students", "scope", "release_time"
    }
    update_data = {k: v for k, v in request.items() if k in allowed}

    if "term_code" in update_data and isinstance(update_data["term_code"], str):
        if update_data["term_code"].strip().upper() in ("", "NONE", "OPTIONAL"):
            update_data["term_code"] = None

    if "counts_toward_result" in update_data:
        update_data["counts_toward_result"] = bool(update_data["counts_toward_result"])

    if "xp_reward" in update_data and update_data["xp_reward"] is not None:
        update_data["xp_reward"] = int(update_data["xp_reward"])

    if "subject" in request and request.get("subject") and not update_data.get("subject_name"):
        update_data["subject_name"] = request.get("subject")

    if "target_classes" in request:
        update_data["target_classes"] = request.get("target_classes") or []
    elif "class" in request and request.get("class"):
        update_data["target_classes"] = [request.get("class")]

    if "applicable_sections" in request:
        update_data["applicable_sections"] = request.get("applicable_sections") or []

    if "target_students" in request or "target_users" in request:
        target_studs = request.get("target_students") or request.get("target_users") or []
        update_data["target_students"] = target_studs
        if target_studs and not update_data.get("target_classes"):
            update_data["scope"] = "Targeted Users"
        elif update_data.get("target_classes"):
            update_data["scope"] = "Target Classes"

    status_val = update_data.get("status")
    if request.get("enforce_question_marks") and status_val in ("published", "scheduled", "ready"):
        q_res = await sb.table("exam_questions").select("id, marks").eq("exam_id", exam_id).aexecute()
        q_data = q_res.data or []
        if not q_data:
            raise HTTPException(
                status_code=400,
                detail="Cannot schedule or publish an exam with 0 questions. Please add questions using the Paper Builder first."
            )
        added_marks = sum(float(q.get("marks") or 0.0) for q in q_data)
        total_marks = float(update_data.get("total_marks") or check_exam.data.get("total_marks") or 100)
        if added_marks != total_marks:
            raise HTTPException(
                status_code=400,
                detail=f"Cannot assign or publish the exam because the total marks of added questions ({added_marks:.0f} Marks) does not match the exam total marks ({total_marks:.0f} Marks)."
            )
    
    # translate class to target_classes
    class_val = request.get("class") or request.get("class_id")
    if class_val and not update_data.get("target_classes"):
        update_data["target_classes"] = [class_val]

    # translate subject name to subject_id
    subject_name = request.get("subject_name") or request.get("subject")
    if subject_name and not update_data.get("subject_id"):
        subj_acad = await sb.table("academic_subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name).is_("deleted_at", "null").limit(1).maybe_single().aexecute()
        if subj_acad.data:
            update_data["subject_id"] = subj_acad.data["id"]
        else:
            target_classes = update_data.get("target_classes") or check_exam.data.get("target_classes")
            class_val = target_classes[0] if (target_classes and len(target_classes) > 0) else None

            subj_query = sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name)
            if class_val:
                subj_query = subj_query.eq("class", class_val)
            subj_res = await subj_query.limit(1).maybe_single().aexecute()
            if subj_res.data:
                update_data["subject_id"] = subj_res.data["id"]
            else:
                subj_res_fallback = await sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name).limit(1).maybe_single().aexecute()
                if subj_res_fallback.data:
                    update_data["subject_id"] = subj_res_fallback.data["id"]

    # Verify teacher is assigned to these target classes on update
    if "target_classes" in update_data and update_data["target_classes"] and user.get("role") == "teacher":
        tt_res = await sb.table("timetable").select("class").eq("institute_id", institute_id).eq("teacher_id", user["id"]).aexecute()
        assigned_classes = {row["class"].strip().upper() for row in (tt_res.data or []) if row.get("class")}
        for tc in update_data["target_classes"]:
            if tc.strip().upper() not in assigned_classes:
                raise HTTPException(
                    status_code=403,
                    detail=f"You are not authorized to assign exams to class '{tc}'. You are only assigned to: {', '.join(assigned_classes)}"
                )
        
    # extract duration digits from string if it comes as "90 mins"
    dur_val = request.get("duration_minutes") or request.get("duration")
    if dur_val is not None:
        if isinstance(dur_val, str):
            digits = "".join([c for c in dur_val if c.isdigit()])
            duration_minutes = int(digits) if digits else 90
        else:
            duration_minutes = int(dur_val)
        update_data["duration_minutes"] = duration_minutes
        
    # ensure start_time is translated or formatted
    from datetime import timezone, timedelta
    def parse_to_utc_dt(s: str) -> datetime:
        if not s:
            return None
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        try:
            dt = datetime.fromisoformat(s)
        except ValueError:
            from dateutil.parser import parse
            dt = parse(s)
        if dt.tzinfo is None:
            # Naive datetime. Assume Indian Standard Time (+5:30)
            dt = dt.replace(tzinfo=timezone(timedelta(hours=5, minutes=30)))
        return dt.astimezone(timezone.utc)

    start_time_raw = request.get("start_time")
    exam_date = request.get("exam_date") or check_exam.data.get("exam_date")
    if start_time_raw and "T" not in str(start_time_raw) and "-" not in str(start_time_raw) and exam_date:
        start_time_raw = f"{exam_date}T{start_time_raw}"
    elif not start_time_raw and not check_exam.data.get("start_time") and exam_date:
        start_time_raw = f"{exam_date}T09:00:00"
            
    if start_time_raw:
        try:
            start_dt = parse_to_utc_dt(start_time_raw)
            update_data["start_time"] = start_dt.isoformat()
            
            # Recalculate end_time if start_time or duration_minutes is changed
            dur_val = update_data.get("duration_minutes") or check_exam.data.get("duration_minutes") or 90
            update_data["end_time"] = (start_dt + timedelta(minutes=dur_val)).isoformat()
        except Exception as e:
            print("Error parsing start_time on update in backend:", e)
    elif "duration_minutes" in update_data:
        existing_start = check_exam.data.get("start_time")
        if existing_start:
            try:
                start_dt = parse_to_utc_dt(existing_start)
                dur_val = update_data["duration_minutes"]
                update_data["end_time"] = (start_dt + timedelta(minutes=dur_val)).isoformat()
            except Exception as e:
                print("Error recalculating end_time on duration update:", e)

    # Normalize release_time to UTC if provided
    release_time_raw = update_data.get("release_time")
    if release_time_raw:
        try:
            release_dt = parse_to_utc_dt(release_time_raw)
            update_data["release_time"] = release_dt.isoformat()
        except Exception as e:
            print("Error parsing release_time in backend:", e)

    # Validate release_time is before start_time
    final_start_time = update_data.get("start_time") or check_exam.data.get("start_time")
    final_release_time = update_data.get("release_time") or check_exam.data.get("release_time")
    if final_release_time and final_start_time:
        try:
            start_dt = parse_to_utc_dt(final_start_time)
            release_dt = parse_to_utc_dt(final_release_time)
            if release_dt >= start_dt:
                raise HTTPException(
                    status_code=400,
                    detail="Publish (release) date/time must be earlier than the exam start date/time."
                )
        except HTTPException:
            raise
        except Exception as e:
            print("Error validating release_time:", e)
        
    if not update_data:
        raise HTTPException(status_code=400, detail="No valid fields provided")
        
    res = await sb.table("exams").update(update_data).eq("id", exam_id).aexecute()
    return {"success": True, "message": "Exam updated", "data": res.data[0] if res.data else {}}


@router.delete("/exams/{exam_id}")
async def teacher_delete_exam(
    exam_id: str,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id),
):
    sb = get_supabase()
    # verify teacher owns this exam or it is in the same institute
    check_exam = await sb.table("exams").select("*").eq("id", exam_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not check_exam.data:
        raise HTTPException(status_code=404, detail="Exam not found")
    if check_exam.data.get("teacher_id") != user["id"] and user.get("role") == "teacher":
        raise HTTPException(status_code=403, detail="You do not have permission to delete this exam")
        
    # delete associated sessions, submissions, questions to prevent foreign key errors
    await sb.table("exam_sessions").delete().eq("exam_id", exam_id).aexecute()
    await sb.table("exam_submissions").delete().eq("exam_id", exam_id).aexecute()
    await sb.table("exam_questions").delete().eq("exam_id", exam_id).aexecute()
    
    await sb.table("exams").delete().eq("id", exam_id).aexecute()
    return {"success": True, "message": "Exam deleted"}


@router.get("/question-bank")
async def teacher_get_question_bank(
    subject: str = None, 
    subject_id: str = None,
    difficulty: str = None, 
    class_name: str = None,
    class_id: str = None,
    chapter: str = None,
    question_type: str = None,
    status: str = None,
    search: str = None,
    tag: str = None,
    page: int = 1,
    page_size: int = 50,
    sort_by: str = "created_at",
    sort_order: str = "desc",
    user=Depends(require_exam_access), 
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    # 1. Base query for active questions
    query = sb.table("question_bank").select("*, subjects(name)").eq("institute_id", institute_id).is_("deleted_at", "null")

    # 2. Subject filter
    if subject and subject != "All":
        subj_res = await sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject).aexecute()
        if subj_res.data:
            subj_ids = [s["id"] for s in subj_res.data]
            query = query.in_("subject_id", subj_ids)
        else:
            query = query.eq("subject_id", "00000000-0000-0000-0000-000000000000")
    elif subject_id and subject_id != "All":
        query = query.eq("subject_id", subject_id)

    # 3. Class filter
    if class_name and class_name != "All":
        query = query.eq("class_name", class_name)
    elif class_id and class_id != "All":
        query = query.eq("class_id", class_id)

    # 4. Chapter filter
    if chapter and chapter != "All":
        query = query.eq("chapter", chapter)

    # 5. Difficulty filter
    if difficulty and difficulty != "All":
        query = query.ilike("difficulty", difficulty)

    # 6. Question type filter
    if question_type and question_type != "All":
        qt = question_type.lower()
        if qt in ("mcq", "multiple choice", "multiple choice (mcq)"):
            query = query.in_("question_type", ["mcq", "single_select", "multi_select"])
        elif qt in ("short", "short_answer", "short answer"):
            query = query.in_("question_type", ["short_answer", "short"])
        elif qt in ("long", "long_answer", "long answer"):
            query = query.in_("question_type", ["long_answer", "long"])
        elif qt == "others":
            query = query.not_.in_("question_type", ["mcq", "single_select", "multi_select", "short_answer", "short", "long_answer", "long"])
        else:
            query = query.eq("question_type", qt)

    # 7. Status filter
    if status and status != "All":
        query = query.ilike("status", status)

    # 8. Keyword search
    if search and search.strip():
        s = search.strip()
        query = query.or_(f"question_text.ilike.%{s}%,question_code.ilike.%{s}%,title.ilike.%{s}%,chapter.ilike.%{s}%,topic.ilike.%{s}%")

    # 9. Order
    allowed_qb_sorts = {
        "question_text": "question_text",
        "question_type": "question_type",
        "class_name": "class_name",
        "chapter": "chapter",
        "difficulty": "difficulty",
        "marks": "marks",
        "status": "status",
        "created_at": "created_at",
    }
    ascending = (sort_order.lower() == "asc")
    if sort_by and sort_by.strip().lower() == "subject":
        res = await query.order("created_at", ascending=False).aexecute()
        all_filtered = sorted(
            res.data or [],
            key=lambda q: ((q.get("subjects") or {}).get("name") or q.get("subject_name") or "").lower(),
            reverse=not ascending,
        )
    else:
        db_col = allowed_qb_sorts.get((sort_by or "created_at").strip().lower(), "created_at")
        query = query.order(db_col, ascending=ascending)
        # 10. Execute filtered query
        res = await query.aexecute()
        all_filtered = res.data or []
    filtered_total = len(all_filtered)

    # Pagination slice
    limit = max(1, min(page_size, 200))
    offset = (max(1, page) - 1) * limit
    paged_questions = all_filtered[offset:offset + limit]

    # 11. KPI calculation across all questions in the institute
    all_q_res = await sb.table("question_bank").select("id, question_type, difficulty, status, subject_id").eq("institute_id", institute_id).is_("deleted_at", "null").aexecute()
    all_questions = all_q_res.data or []

    total_count = len(all_questions)
    mcq_count = sum(1 for q in all_questions if str(q.get("question_type", "")).lower() in ("mcq", "single_select", "multi_select"))
    short_count = sum(1 for q in all_questions if str(q.get("question_type", "")).lower() in ("short_answer", "short"))
    long_count = sum(1 for q in all_questions if str(q.get("question_type", "")).lower() in ("long_answer", "long"))
    others_count = total_count - (mcq_count + short_count + long_count)
    approved_count = sum(1 for q in all_questions if str(q.get("status", "")).lower() == "approved")
    pending_count = sum(1 for q in all_questions if str(q.get("status", "")).lower() in ("pending_review", "pending"))
    draft_count = sum(1 for q in all_questions if str(q.get("status", "")).lower() == "draft")
    unique_subjects = len(set(q.get("subject_id") for q in all_questions if q.get("subject_id")))

    kpis = {
        "total": total_count,
        "mcq": mcq_count,
        "short_answer": short_count,
        "long_answer": long_count,
        "others": others_count,
        "approved": approved_count,
        "pending_review": pending_count,
        "draft": draft_count,
        "subjects_count": unique_subjects
    }

    return {
        "success": True,
        "institute_id": institute_id,
        "data": {
            "questions": paged_questions,
            "total": filtered_total,
            "page": page,
            "page_size": limit,
            "total_pages": max(1, (filtered_total + limit - 1) // limit),
            "kpis": kpis
        }
    }


@router.post("/question-bank")
async def teacher_add_question_bank(
    request: dict, 
    user=Depends(require_exam_access), 
    institute_id=Depends(require_institute_id)
):
    if not (request.get("question_text") or "").strip():
        raise HTTPException(status_code=422, detail="question_text is required")
    sb = get_supabase()
    subject_name = request.get("subject")
    subject_id = request.get("subject_id")
    class_name = request.get("class_name") or request.get("class") or request.get("class_id")

    if not subject_id and subject_name:
        subj_query = sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name)
        if class_name:
            subj_query = subj_query.eq("class", class_name)
        subj_res = await subj_query.limit(1).maybe_single().aexecute()
        if subj_res.data:
            subject_id = subj_res.data["id"]
        else:
            subj_res_fallback = await sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name).limit(1).maybe_single().aexecute()
            if subj_res_fallback.data:
                subject_id = subj_res_fallback.data["id"]

    if not subject_id:
        subj_res = await sb.table("subjects").select("id").eq("institute_id", institute_id).limit(1).maybe_single().aexecute()
        if subj_res.data:
            subject_id = subj_res.data["id"]

    # Generate question code if not provided
    q_code = request.get("question_code")
    if not q_code:
        import random, time
        subj_prefix = (subject_name or "QB")[:4].upper()
        q_code = f"QB-{subj_prefix}-{random.randint(100, 999)}"

    new_q = {
        "institute_id": institute_id,
        "teacher_id": user["id"],
        "created_by": user["id"],
        "subject_id": subject_id,
        "class_id": request.get("class_id"),
        "section_id": request.get("section_id"),
        "class_name": class_name or "Class 10",
        "chapter": request.get("chapter", ""),
        "topic": request.get("topic", ""),
        "question_code": q_code,
        "title": request.get("title", ""),
        "question_text": request.get("question_text"),
        "question_type": _normalize_question_type(request.get("question_type")),
        "options": request.get("options"),
        "correct_answer": request.get("correct_answer"),
        "difficulty": request.get("difficulty", "Medium"),
        "marks": int(request.get("marks", 1) or 1),
        "negative_marks": float(request.get("negative_marks", 0.0) or 0.0),
        "language_code": request.get("language_code", "en"),
        "explanation": request.get("explanation", ""),
        "model_answer": request.get("model_answer", ""),
        "rubric": request.get("rubric") or {},
        "tags": request.get("tags") or [],
        "source_type": request.get("source_type", "teacher_created"),
        "source_reference": request.get("source_reference", ""),
        "status": request.get("status", "approved"),
        "attachments": request.get("attachments") or [],
        "child_questions": request.get("child_questions") or []
    }

    res = await sb.table("question_bank").insert(new_q).aexecute()
    created = res.data[0] if res.data else new_q

    # Log to question_bank_history
    try:
        await sb.table("question_bank_history").insert({
            "question_id": created.get("id"),
            "institute_id": institute_id,
            "action": "created",
            "performed_by": user["id"],
            "comments": "Question created"
        }).aexecute()
    except Exception:
        pass

    return {"success": True, "institute_id": institute_id, "data": created}


@router.put("/question-bank/{question_id}")
async def teacher_update_question_bank(
    question_id: str, 
    request: dict, 
    user=Depends(require_exam_access), 
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    check_q = await sb.table("question_bank").select("*").eq("id", question_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not check_q.data:
        raise HTTPException(status_code=404, detail="Question not found")
        
    allowed = {
        "question_text", "question_type", "options", "correct_answer", "difficulty", "marks",
        "negative_marks", "chapter", "topic", "class_id", "section_id", "academic_session_id",
        "class_name", "question_code", "title", "language_code", "explanation", "model_answer",
        "rubric", "tags", "source_type", "source_reference", "status", "rejection_reason",
        "attachments", "child_questions", "is_active"
    }
    updates = {k: v for k, v in request.items() if k in allowed}
    if "question_type" in updates:
        updates["question_type"] = _normalize_question_type(updates["question_type"])
    if "marks" in updates and updates["marks"] is not None:
        updates["marks"] = int(updates["marks"])
    if "negative_marks" in updates and updates["negative_marks"] is not None:
        updates["negative_marks"] = float(updates["negative_marks"])
    
    subject_name = request.get("subject")
    class_name = request.get("class") or request.get("class_name")
    if subject_name:
        subj_query = sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name)
        if class_name:
            subj_query = subj_query.eq("class", class_name)
        subj_res = await subj_query.limit(1).maybe_single().aexecute()
        if subj_res.data:
            updates["subject_id"] = subj_res.data["id"]
        else:
            subj_res_fallback = await sb.table("subjects").select("id").eq("institute_id", institute_id).eq("name", subject_name).limit(1).maybe_single().aexecute()
            if subj_res_fallback.data:
                updates["subject_id"] = subj_res_fallback.data["id"]

    # Increment version
    current_ver = check_q.data.get("version_number", 1) or 1
    updates["version_number"] = current_ver + 1

    res = await sb.table("question_bank").update(updates).eq("id", question_id).aexecute()
    updated = res.data[0] if res.data else updates

    # Record snapshot in versions
    try:
        await sb.table("question_bank_versions").insert({
            "question_id": question_id,
            "institute_id": institute_id,
            "version_number": current_ver,
            "snapshot": check_q.data,
            "changed_by": user["id"],
            "change_summary": "Question updated"
        }).aexecute()
    except Exception:
        pass

    return {"success": True, "institute_id": institute_id, "data": updated}


@router.delete("/question-bank/{question_id}")
async def teacher_delete_question_bank(
    question_id: str, 
    user=Depends(require_exam_access), 
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    # Soft delete
    import datetime
    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()
    await sb.table("question_bank").update({"deleted_at": now_iso, "is_active": False}).eq("id", question_id).eq("institute_id", institute_id).aexecute()
    return {"success": True, "institute_id": institute_id, "message": "Question deleted"}


@router.post("/question-bank/bulk-action")
async def teacher_bulk_question_bank_action(
    request: dict,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id),
):
    """Bulk approve, set difficulty, set draft, or soft-delete selected question bank items."""
    import datetime
    question_ids = [str(qid).strip() for qid in (request.get("question_ids") or []) if str(qid).strip()]
    action = str(request.get("action") or "").strip().upper()
    if not question_ids:
        raise HTTPException(status_code=400, detail="No question IDs provided")

    sb = get_supabase()
    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()

    if action == "BULK_DELETE":
        await sb.table("question_bank").update({"deleted_at": now_iso, "is_active": False}).in_("id", question_ids).eq("institute_id", institute_id).aexecute()
        return {"success": True, "affected_count": len(question_ids), "message": f"Deleted {len(question_ids)} question(s)"}
    elif action == "BULK_APPROVE":
        await sb.table("question_bank").update({"status": "approved", "updated_at": now_iso}).in_("id", question_ids).eq("institute_id", institute_id).aexecute()
        return {"success": True, "affected_count": len(question_ids), "message": f"Approved {len(question_ids)} question(s)"}
    elif action == "BULK_DRAFT":
        await sb.table("question_bank").update({"status": "draft", "updated_at": now_iso}).in_("id", question_ids).eq("institute_id", institute_id).aexecute()
        return {"success": True, "affected_count": len(question_ids), "message": f"Moved {len(question_ids)} question(s) to Draft"}
    elif action == "BULK_CHANGE_DIFFICULTY":
        difficulty = str(request.get("difficulty") or "").strip()
        if not difficulty:
            raise HTTPException(status_code=400, detail="difficulty is required")
        await sb.table("question_bank").update({"difficulty": difficulty, "updated_at": now_iso}).in_("id", question_ids).eq("institute_id", institute_id).aexecute()
        return {"success": True, "affected_count": len(question_ids), "message": f"Updated difficulty for {len(question_ids)} question(s)"}

    raise HTTPException(status_code=400, detail=f"Unsupported bulk action: {action}")


@router.post("/question-bank/{question_id}/duplicate")
async def teacher_duplicate_question_bank(
    question_id: str,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    original_res = await sb.table("question_bank").select("*").eq("id", question_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not original_res.data:
        raise HTTPException(status_code=404, detail="Question not found")
    q = original_res.data
    q_copy = dict(q)
    q_copy.pop("id", None)
    q_copy.pop("created_at", None)
    q_copy.pop("updated_at", None)
    q_copy["title"] = f"Copy of {q.get('title') or q.get('question_text', '')[:30]}"
    q_copy["question_code"] = f"{q.get('question_code', 'QB')}-COPY"
    q_copy["status"] = "draft"
    q_copy["created_by"] = user["id"]
    q_copy["teacher_id"] = user["id"]
    q_copy["version_number"] = 1
    q_copy["usage_count"] = 0
    res = await sb.table("question_bank").insert(q_copy).aexecute()
    return {"success": True, "institute_id": institute_id, "data": res.data[0]}


@router.post("/question-bank/{question_id}/approve")
async def teacher_approve_question_bank(
    question_id: str,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    import datetime
    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()
    res = await sb.table("question_bank").update({
        "status": "approved",
        "approved_by": user["id"],
        "approved_at": now_iso
    }).eq("id", question_id).eq("institute_id", institute_id).aexecute()
    return {"success": True, "institute_id": institute_id, "data": res.data[0] if res.data else {}}


@router.get("/question-bank/chapters")
async def teacher_get_question_bank_chapters(
    subject: Optional[str] = None,
    class_name: Optional[str] = None,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    query = sb.table("question_bank").select("chapter").eq("institute_id", institute_id).is_("deleted_at", "null")
    if class_name and class_name != "All":
        query = query.eq("class_name", class_name)
    res = await query.aexecute()
    chapters = sorted(list(set(row["chapter"] for row in (res.data or []) if row.get("chapter"))))
    return {"success": True, "institute_id": institute_id, "data": chapters}


@router.get("/question-bank/classes")
async def teacher_get_question_bank_classes(
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    # 1. Fetch classes from academic_classes (SSOT)
    classes_res = await sb.table("academic_classes").select("name").eq("institute_id", institute_id).is_("deleted_at", "null").eq("status", "ACTIVE").aexecute()
    class_names = [c["name"] for c in (classes_res.data or []) if c.get("name")]
    return {"success": True, "institute_id": institute_id, "data": sorted(list(set(class_names)))}


@router.get("/question-bank/export-template")
async def export_question_template(type: str = "mcq", subject: str = None):
    subj_name = subject.strip() if (subject and subject.strip()) else None
    active_sub = subj_name or "Physics"
    
    import csv
    import io
    from fastapi.responses import StreamingResponse
    
    output = io.StringIO()
    writer = csv.writer(output)
    writer.writerow(["subject", "question_text", "question_type", "options", "correct_answer", "difficulty", "marks", "chapter"])
    
    t = type.lower()
    if t == "all":
        writer.writerow([
            active_sub,
            "What is the SI unit of force?",
            QuestionType.single_select.value,
            "Newton|Joule|Pascal|Watt",
            "A",
            "Easy",
            "1",
            "Mechanics"
        ])
        writer.writerow([
            active_sub,
            "Which of the following are Newton's laws of motion?",
            QuestionType.multi_select.value,
            "Law of Inertia|Law of Acceleration|Law of Action-Reaction|Law of Gravity",
            "A,B,C",
            "Medium",
            "2",
            "Mechanics"
        ])
        writer.writerow([
            active_sub,
            "Explain the function of mitochondria.",
            QuestionType.subjective.value,
            "",
            "Mitochondria generate chemical energy in the form of ATP to power cell activities.",
            "Medium",
            "3",
            "Cell Biology"
        ])
    elif t in ("single_select", "mcq", "true_false"):
        writer.writerow([
            active_sub,
            "What is the SI unit of force?",
            QuestionType.single_select.value,
            "Newton|Joule|Pascal|Watt",
            "A",
            "Easy",
            "1",
            "Mechanics"
        ])
    elif t in ("multi_select", "multi_correct"):
        writer.writerow([
            active_sub,
            "Which of the following are Newton's laws of motion?",
            QuestionType.multi_select.value,
            "Law of Inertia|Law of Acceleration|Law of Action-Reaction|Law of Gravity",
            "A,B,C",
            "Medium",
            "2",
            "Mechanics"
        ])
    elif t in ("subjective", "short_answer", "long_answer"):
        writer.writerow([
            active_sub,
            "Explain the function of mitochondria.",
            QuestionType.subjective.value,
            "",
            "Mitochondria generate chemical energy in the form of ATP to power cell activities.",
            "Medium",
            "3",
            "Cell Biology"
        ])
    else:
        writer.writerow([
            active_sub,
            "What is the SI unit of force?",
            QuestionType.single_select.value,
            "Newton|Joule|Pascal|Watt",
            "A",
            "Easy",
            "1",
            "Mechanics"
        ])
        
    content = output.getvalue()
    return StreamingResponse(
        io.BytesIO(content.encode("utf-8")), 
        media_type="text/csv", 
        headers={"Content-Disposition": f"attachment; filename=template_{type}.csv"}
    )


@router.post("/question-bank/bulk-upload")
async def bulk_upload_questions(
    request: dict,
    user=Depends(require_exam_access),
    institute_id=Depends(require_institute_id)
):
    sb = get_supabase()
    csv_content = request.get("csv_content", "")
    subject_name = request.get("subject", "Physics")
    question_type = request.get("question_type", "mcq")
    
    # Retrieve all subjects for the institute to resolve names dynamically
    subj_res_all = await sb.table("subjects").select("id, name").eq("institute_id", institute_id).aexecute()
    subjects_map = {s["name"].lower().strip(): s["id"] for s in subj_res_all.data} if subj_res_all.data else {}
    
    # Get a fallback subject ID matching subject_name from payload or fallback to first subject
    default_subject_id = None
    if subjects_map:
        default_subject_id = subjects_map.get(subject_name.lower().strip())
        if not default_subject_id:
            default_subject_id = list(subjects_map.values())[0]
            
    if not default_subject_id:
        raise HTTPException(status_code=400, detail="No subjects configured in the database. Please create a subject first.")

    import csv
    import io
    
    # Strip UTF-8 BOM if present
    cleaned_csv = csv_content.strip().lstrip("\ufeff")
    f = io.StringIO(cleaned_csv)
    reader = csv.DictReader(f)
    pending_questions = []
    
    def map_question_type(val: str) -> str:
        v = val.lower().strip()
        if v in ("single_select", "mcq", "true_false"):
            return "single_select"
        elif v in ("multi_select", "multi_correct"):
            return "multi_select"
        elif v in ("subjective", "short_answer", "long_answer"):
            return "subjective"
        else:
            raise HTTPException(status_code=400, detail=f"Invalid or unsupported question type: '{val}'")

    for row in reader:
        # Normalize keys: lowercase, stripped of spaces, check for None key/values
        cleaned_row = {
            (k.lower().strip() if k is not None else ""): (v.strip() if v is not None else "")
            for k, v in row.items()
        }
        
        q_text = cleaned_row.get("question_text")
        if not q_text:
            continue
        
        # Resolve subject name per row if available, else use default_subject_id
        row_subject_name = cleaned_row.get("subject") or ""
        row_subject_id = default_subject_id
        if row_subject_name:
            matched_id = subjects_map.get(row_subject_name.lower().strip())
            if matched_id:
                row_subject_id = matched_id
        
        row_q_type = cleaned_row.get("question_type") or question_type
        mapped_type = map_question_type(row_q_type)
        
        options = None
        correct = ""
        
        if mapped_type in ("single_select", "multi_select"):
            opts_str = cleaned_row.get("options", "")
            if opts_str:
                options = [o.strip() for o in opts_str.split("|") if o.strip()]
            else:
                options = []
            if len(options) < 2:
                raise HTTPException(status_code=400, detail=f"Select question must have at least 2 options. Found: '{opts_str}'")
                
            correct_ans = cleaned_row.get("correct_answer") or cleaned_row.get("correct_answers") or cleaned_row.get("model_answer") or ""
            correct_ans = correct_ans.strip()
            
            if mapped_type == "single_select":
                if len(correct_ans) != 1 or not correct_ans.isalpha():
                    raise HTTPException(status_code=400, detail=f"Correct answer for single_select must be a single letter (A-Z). Found: '{correct_ans}'")
                letter = correct_ans.upper()
                idx = ord(letter) - ord('A')
                if idx < 0 or idx >= len(options):
                    raise HTTPException(status_code=400, detail=f"Correct answer letter '{letter}' is out of range for the {len(options)} options provided.")
                correct = letter
            else:  # multi_select
                letters = [l.strip().upper() for l in correct_ans.split(",") if l.strip()]
                if not letters:
                    raise HTTPException(status_code=400, detail=f"Correct answer for multi_select must contain comma-separated letters. Found: '{correct_ans}'")
                for letter in letters:
                    if len(letter) != 1 or not letter.isalpha():
                        raise HTTPException(status_code=400, detail=f"Invalid letter in correct_answer for multi_select: '{letter}'")
                    idx = ord(letter) - ord('A')
                    if idx < 0 or idx >= len(options):
                        raise HTTPException(status_code=400, detail=f"Correct answer letter '{letter}' is out of range for the {len(options)} options provided.")
                sorted_letters = sorted(list(set(letters)))
                correct = ",".join(sorted_letters)
        else:  # subjective
            options = None
            correct = cleaned_row.get("correct_answer") or cleaned_row.get("model_answer") or ""
                
        diff = cleaned_row.get("difficulty", "Medium")
        
        try:
            marks = int(cleaned_row.get("marks", "1") or "1")
        except ValueError:
            marks = 1
            
        chap = cleaned_row.get("chapter", "")
        
        new_q = {
            "institute_id": institute_id,
            "teacher_id": user["id"],
            "subject_id": row_subject_id,
            "question_text": q_text,
            "question_type": mapped_type,
            "options": options,
            "correct_answer": correct,
            "difficulty": diff,
            "marks": marks,
            "chapter": chap
        }
        pending_questions.append(new_q)

    inserted = []
    if pending_questions:
        res = await sb.table("question_bank").insert(pending_questions).aexecute()
        inserted = res.data or []
            
    return {"success": True, "count": len(inserted), "questions": inserted}


