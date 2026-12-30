"""RAG API - Knowledge base document management."""
from fastapi import APIRouter, Depends, UploadFile, File, Form, HTTPException
from app.middleware.auth import get_current_user, require_institute_id, require_module_rbac
from app.services.supabase_client import get_supabase
from app.services.rag_service import ingest_document
from app.models import GenericResponse
from app.config import settings

router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("ai_chat.screen.main.view", "ai_insights.screen.main.view", "academic_teacher_portal.screen.ai_chat.view", "academic_student_portal.screen.ai_chat.view"),
        create_keys=("ai_chat.screen.main.create", "ai_insights.screen.main.view"),
    ))])
@router.post("/ingest", response_model=GenericResponse)
async def ingest(
    file: UploadFile = File(...),
    subject: str = Form(...),
    grade: str = Form(...),
    source: str = Form(...),
    user: dict = Depends(get_current_user),
    institute_id: str = Depends(require_institute_id),
):
    """Upload a PDF document and ingest it into the knowledge base."""
    if str(user.get("role") or "").lower() not in ("teacher", "admin", "super_admin", "director", "principal"):
        raise HTTPException(status_code=403, detail="Access denied: Only teachers and admins can ingest documents")

    if not file.filename or not file.filename.lower().endswith(".pdf"):
        raise HTTPException(status_code=400, detail="Only PDF files are supported")

    max_bytes = 50 * 1024 * 1024
    chunks = []
    total = 0
    while True:
        chunk = await file.read(1024 * 1024)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise HTTPException(status_code=413, detail="PDF exceeds 50 MB limit")
        chunks.append(chunk)
    pdf_bytes = b"".join(chunks)
    if len(pdf_bytes) < 5 or pdf_bytes[:5] != b"%PDF-":
        raise HTTPException(status_code=400, detail="Invalid PDF file header")

    chunk_count = await ingest_document(
        pdf_bytes=pdf_bytes,
        institute_id=institute_id,
        subject=subject,
        grade=grade,
        source=source,
    )

    if chunk_count == 0:
        raise HTTPException(status_code=500, detail="Failed to ingest document")

    return GenericResponse(
        success=True,
        institute_id=institute_id,
        data={"chunks_created": chunk_count, "source": source, "subject": subject, "grade": grade},
        message="Document ingested successfully",
    )


@router.get("/documents", response_model=GenericResponse)
async def list_documents(user: dict = Depends(get_current_user)):
    """List all ingested documents for the institute."""
    sb = get_supabase()
    institute_id = user.get("institute_id", "")
    try:
        r = await sb.table("knowledge_base").select("metadata").eq("metadata->>institute_id", institute_id).aexecute()
        sources = set()
        for row in r.data or []:
            meta = row.get("metadata", {})
            if meta.get("source"):
                sources.add((meta["source"], meta.get("subject", ""), meta.get("grade", "")))

        documents = [
            {"source": s, "subject": sub, "grade": g} for s, sub, g in sorted(sources)
        ]
        return GenericResponse(
            success=True,
            institute_id=institute_id,
            data={"documents": documents, "count": len(documents)},
        )
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to list knowledge base documents: {str(e)}")


@router.delete("/documents/{source}", response_model=GenericResponse)
async def delete_document(source: str, user: dict = Depends(get_current_user)):
    """Delete all chunks of a document by source name."""
    if str(user.get("role") or "").lower() not in ("teacher", "admin", "super_admin", "director", "principal"):
        raise HTTPException(status_code=403, detail="Access denied: Only teachers and admins can delete documents")

    sb = get_supabase()
    institute_id = user.get("institute_id", "")
    try:
        r = await sb.table("knowledge_base").delete().eq("metadata->>source", source).eq("metadata->>institute_id", institute_id).aexecute()
        return GenericResponse(
            success=True,
            institute_id=institute_id,
            data={"deleted": len(r.data) if r.data else 0},
            message="Document deleted successfully",
        )
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to delete document: {str(e)}")