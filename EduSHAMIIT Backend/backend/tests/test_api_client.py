import os
import sys
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from fastapi.testclient import TestClient
from app.main import app
from app.middleware.auth import get_current_user, require_institute_id

# Override dependencies for local testing
app.dependency_overrides[require_institute_id] = lambda: "11111111-1111-1111-1111-111111111111"
app.dependency_overrides[get_current_user] = lambda: {
    "id": "38a93170-997b-4b4c-bc8e-256b93169c23",
    "email": "mathematicsking888@gmail.com",
    "role": "super_admin",
    "institute_id": "11111111-1111-1111-1111-111111111111"
}

client = TestClient(app)
resp = client.get("/api/library/books/filter-options")
print("STATUS:", resp.status_code)
print("RESPONSE:", resp.json())
