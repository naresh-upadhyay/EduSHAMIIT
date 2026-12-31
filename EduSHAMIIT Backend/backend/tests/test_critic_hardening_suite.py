import os
import inspect
import pytest
from fastapi.testclient import TestClient

os.environ.setdefault("TESTING", "1")

from app.main import app  # noqa: E402
from app.services import db_pool, minio_client  # noqa: E402
from app.api import live_classes, documents, calls, collab_editor  # noqa: E402
from app.services import exam_monitoring_ws  # noqa: E402


def test_observability_probes_and_request_id():
    client = TestClient(app)

    r_live = client.get("/livez", headers={"X-Request-ID": "trace-edu-123"})
    assert r_live.status_code == 200
    assert r_live.json()["status"] == "alive"
    assert r_live.headers.get("X-Request-ID") == "trace-edu-123"

    r_ready = client.get("/readyz")
    assert r_ready.status_code == 200
    assert r_ready.headers.get("X-Request-ID")

    r_metrics = client.get("/metrics")
    assert r_metrics.status_code == 200
    assert "edushamiit_http_requests_total" in r_metrics.text
    assert "edushamiit_http_5xx_total" in r_metrics.text


def test_db_identifier_validation_blocks_sql_injection():
    with pytest.raises(ValueError):
        db_pool.call_sp_tx_sync("public.foo; DROP TABLE profiles;--")


def test_minio_removes_anonymous_bucket_policy_and_livekit_fail_closed():
    src = inspect.getsource(minio_client.StorageClient.ensure_bucket_and_public_policy)
    assert '"Principal": "*"' not in src

    cfg_src = inspect.getsource(live_classes._get_livekit_config)
    assert "secretkey_edushamiit_livekit_2026_secure" not in cfg_src


def test_websocket_and_upload_hardening_guards():
    ws_src = inspect.getsource(live_classes.live_class_websocket)
    assert "_ALLOWED_WS_CLIENT_EVENT_TYPES" in ws_src
    assert "code=1008" in ws_src

    assert "raise" in inspect.getsource(collab_editor)
    assert "raise" in inspect.getsource(exam_monitoring_ws)
    assert "redis_password_2026" not in inspect.getsource(calls)
    assert "redis_password_2026" not in inspect.getsource(documents)
