import asyncio
from app.services.db_pool import call_sp


async def auto_submit_expired_exams():
    try:
        await call_sp("fn_exam_auto_submit_expired")
    except Exception as e:
        print(f"[ExamCleanup] Error in auto_submit_expired_exams: {e}")


async def start_exam_cleanup_scheduler(interval_seconds: int = 30):
    print(f"[ExamCleanup] Starting background auto-submit cleanup scheduler (interval: {interval_seconds}s)")
    while True:
        await auto_submit_expired_exams()
        await asyncio.sleep(interval_seconds)
