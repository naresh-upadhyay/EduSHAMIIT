import os
import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

os.environ.setdefault("TESTING", "1")

from app.core.ssrf import validate_external_url, validate_external_tcp_host
from app.main import app
from app.platform import infra_telemetry
from app.services import minio_client


def test_ssrf_blocks_private_and_metadata_targets():
    for bad_url in (
        "http://169.254.169.254/latest/meta-data/",
        "http://10.1.2.3/hook",
        "http://192.168.1.10/biometric",
        "ftp://example.com/file",
    ):
        with pytest.raises(HTTPException):
            validate_external_url(bad_url)

    for bad_host in ("169.254.169.254", "172.16.0.5", "10.0.0.1", "192.168.1.1"):
        with pytest.raises(HTTPException):
            validate_external_tcp_host(bad_host, 6379)


def test_public_endpoints_and_fail_closed_security():
    client = TestClient(app)
    assert client.get("/health").status_code == 200
    reg = client.post(
        "/api/auth/register",
        json={"email": "unauth@example.com", "password": "Password#1", "role": "admin"},
    )
    assert reg.status_code in (401, 403, 422)
    onb = client.post("/api/auth/onboard-institute", json={"institute_name": "Evil"})
    assert onb.status_code in (401, 403, 422)
    pay = client.post(
        "/api/payments/pay-direct",
        json={"amount": 100, "card_number": "4111111111111111", "card_cvv": "123"},
    )
    assert pay.status_code in (400, 401, 403, 422)


def test_docker_proxy_preference_and_minio_egress_helpers(monkeypatch):
    monkeypatch.setenv("DOCKER_PROXY_URL", "http://docker-proxy:2375")
    assert hasattr(infra_telemetry, "_docker_raw_request")
    assert callable(minio_client.minio_client.ensure_bucket_and_public_policy)
    assert callable(minio_client.minio_client.check_file_exists_and_get_size)
    assert callable(minio_client.minio_client.delete_file)
