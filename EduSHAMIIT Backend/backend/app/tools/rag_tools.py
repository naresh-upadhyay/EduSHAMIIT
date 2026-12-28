"""
RAG LangChain Tools — Gemini-powered curriculum search.
Uses PaddedGoogleEmbeddings from rag_service to embed queries
and search the institute's knowledge base via Supabase pgvector.
"""
import os
from langchain_core.tools import tool
from app.services.rag_service import PaddedGoogleEmbeddings


def get_rag_tools(institute_id: str) -> list:
    """Return RAG search tools scoped to this institute."""

    @tool
    def search_curriculum(query: str, subject: str = "", grade: str = "", k: int = 5) -> str:
        """
        Search the institute's curriculum, textbooks, past papers, and study materials
        to find relevant content for answering academic questions.
        Use this tool FIRST for any academic question before generating an answer.

        Args:
            query: the student's question in natural language
            subject: optional filter (e.g. 'Mathematics', 'Physics')
            grade: optional filter (e.g. 'Class 10', 'Class 12')
            k: number of results to return (default 5)
        """
        try:
            from langchain_community.vectorstores import SupabaseVectorStore
            from app.services.supabase_client import get_supabase

            filter_dict: dict = {"institute_id": institute_id}
            if subject:
                filter_dict["subject"] = subject
            if grade:
                filter_dict["grade"] = grade

            embeddings = PaddedGoogleEmbeddings()
            vector_store = SupabaseVectorStore(
                client=get_supabase(),
                embedding=embeddings,
                table_name="knowledge_base",
                query_name="match_documents",
            )

            from app.services.ai_security import detect_direct_prompt_injection, sanitize_untrusted_text

            if detect_direct_prompt_injection(query, mode="internal"):
                return "Blocked unsafe curriculum search query."

            docs = vector_store.similarity_search(query, k=k, filter=filter_dict)
            if not docs:
                return "No relevant curriculum content found. Answering from general knowledge."

            formatted = []
            for d in docs:
                src = sanitize_untrusted_text(str(d.metadata.get("source", "Unknown")), label="source", max_chars=120, wrap_spotlight=False)[0]
                body, _ = sanitize_untrusted_text(d.page_content, label="curriculum_doc", max_chars=2500, wrap_spotlight=True)
                formatted.append(f"[Source: {src}]\n{body}")
            return "\n\n---\n\n".join(formatted)
        except Exception as e:
            return f"Search error: {str(e)}"

    @tool
    def get_institute_info() -> str:
        """Get general information about the institute.
        Use when a guest or prospective parent asks about the institute, facilities,
        admission process, or general info."""
        from app.services.supabase_client import get_supabase
        sb = get_supabase()
        try:
            institute = sb.table("institutes").select("*").eq("id", institute_id).single().execute().data
            if not institute:
                return (
                    "Welcome to EduSHAMIIT! For more information about our institute, "
                    "please visit our website or contact the admissions office."
                )

            buf = [f"🏫 {institute.get('name', 'EduSHAMIIT Academy')}:"]
            buf.append(f"  📍 Address: {institute.get('address', 'Contact office for details')}")
            buf.append(f"  📞 Phone: {institute.get('phone', 'N/A')}")
            buf.append(f"  📧 Email: {institute.get('email', 'N/A')}")
            buf.append(f"  🌐 Website: {institute.get('website', 'N/A')}")
            buf.append("")
            buf.append(f"  📋 Classes: {institute.get('classes_offered', 'Nursery to Class 12')}")
            buf.append(f"  👨‍🏫 Total Teachers: {institute.get('total_teachers', 'N/A')}")
            buf.append(f"  👨‍🎓 Total Students: {institute.get('total_students', 'N/A')}")
            buf.append("")
            buf.append("📝 Admission Process:")
            buf.append("  1. Visit the institute or apply online")
            buf.append("  2. Submit required documents")
            buf.append("  3. Entrance test (if applicable)")
            buf.append("  4. Interview with principal")
            buf.append("  5. Fee payment and enrollment")

            return "\n".join(buf)
        except Exception:
            return (
                "Welcome to EduSHAMIIT! For more information about our institute, "
                "facilities, and admission process, please contact our admissions office."
            )

    return [search_curriculum, get_institute_info]
