import os
import json
import boto3
from botocore.client import Config
import httpx


class StorageClient:
    """
    High-Speed MinIO S3 Egress Storage Client.
    Dedicated exclusively to LiveKit Egress recordings (`live-class-recordings` / `live-classes`),
    leaving document uploads, avatars, and backup archives on Supabase Storage.
    """

    def __init__(self):
        raw_endpoint = (
            os.environ.get("MINIO_ENDPOINT")
            or os.environ.get("EGRESS_S3_ENDPOINT")
            or os.environ.get("STORAGE_S3_ENDPOINT")
            or "minio:9000"
        ).strip()
        if raw_endpoint.startswith(("http://", "https://")):
            self.endpoint_url = raw_endpoint
        else:
            self.endpoint_url = f"http://{raw_endpoint}"

        self.access_key = (
            os.environ.get("MINIO_ACCESS_KEY")
            or os.environ.get("MINIO_ROOT_USER")
            or os.environ.get("S3_ACCESS_KEY")
            or os.environ.get("STORAGE_S3_ACCESS_KEY")
            or os.environ.get("S3_PROTOCOL_ACCESS_KEY_ID")
            or ""
        ).strip()
        self.secret_key = (
            os.environ.get("MINIO_SECRET_KEY")
            or os.environ.get("MINIO_ROOT_PASSWORD")
            or os.environ.get("S3_SECRET_KEY")
            or os.environ.get("STORAGE_S3_SECRET_KEY")
            or os.environ.get("S3_PROTOCOL_ACCESS_KEY_SECRET")
            or ""
        ).strip()
        self.bucket_name = (
            os.environ.get("MINIO_BUCKET")
            or os.environ.get("EGRESS_S3_BUCKET")
            or os.environ.get("STORAGE_BUCKET")
            or "live-class-recordings"
        ).strip()

        if not self.access_key or not self.secret_key:
            print("[MinIO Egress] Credentials not set in environment; Egress S3 client disabled.", flush=True)
            self.s3 = None
            return
        try:
            self.s3 = boto3.client(
                "s3",
                endpoint_url=self.endpoint_url,
                aws_access_key_id=self.access_key,
                aws_secret_access_key=self.secret_key,
                config=Config(
                    signature_version="s3v4",
                    s3={"addressing_style": "path"},
                    max_pool_connections=50,
                    retries={"max_attempts": 2},
                    connect_timeout=3,
                    read_timeout=15,
                ),
                region_name="us-east-1",
            )
        except Exception as e:
            print(f"[MinIO Egress] Client init error: {e}", flush=True)
            self.s3 = None

    def ensure_bucket_and_public_policy(self):
        """Ensure Egress recording bucket exists in MinIO (and fallback Supabase bucket if needed)."""
        if self.s3:
            try:
                self.s3.head_bucket(Bucket=self.bucket_name)
            except Exception:
                try:
                    self.s3.create_bucket(Bucket=self.bucket_name)
                    print(f"[MinIO Egress] Created bucket '{self.bucket_name}' at {self.endpoint_url}", flush=True)
                except Exception as e:
                    print(f"[MinIO Egress] create_bucket warning for '{self.bucket_name}': {e}", flush=True)

            # Set fast read-only anonymous object download policy on the recordings bucket if allowed
            try:
                policy = {
                    "Version": "2012-10-17",
                    "Statement": [
                        {
                            "Effect": "Allow",
                            "Principal": {"AWS": ["*"]},
                            "Action": ["s3:GetObject"],
                            "Resource": [f"arn:aws:s3:::{self.bucket_name}/*"],
                        }
                    ],
                }
                self.s3.put_bucket_policy(Bucket=self.bucket_name, Policy=json.dumps(policy))
            except Exception:
                pass

    def check_file_exists_and_get_size(self, class_id: str):
        """Check if recording MP4 exists in MinIO (or fallback Supabase Storage)."""
        candidates = [f"{class_id}.mp4", f"recordings/{class_id}.mp4"]
        if self.s3:
            for key in candidates:
                try:
                    res = self.s3.head_object(Bucket=self.bucket_name, Key=key)
                    return True, int(res.get("ContentLength") or 0)
                except Exception:
                    continue

        # Legacy Supabase Storage fallback check
        for base_url in [
            os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/"),
            "http://storage:5000",
        ]:
            try:
                path = (
                    f"{base_url}/storage/v1/object/public/{self.bucket_name}/{class_id}.mp4"
                    if "5000" not in base_url
                    else f"{base_url}/object/public/{self.bucket_name}/{class_id}.mp4"
                )
                with httpx.Client(timeout=2.5) as client:
                    resp = client.head(path)
                    if resp.status_code == 200:
                        return True, int(resp.headers.get("Content-Length", 0))
            except Exception:
                continue

        return False, 0

    def delete_file(self, filename: str):
        """Delete an egress recording object from MinIO (and clean up Supabase fallback if present)."""
        success = False
        if self.s3:
            try:
                self.s3.delete_object(Bucket=self.bucket_name, Key=filename)
                success = True
            except Exception as e:
                print(f"[MinIO Egress] delete failed for '{filename}': {e}", flush=True)

        try:
            supabase_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
            service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", os.environ.get("SERVICE_ROLE_KEY", ""))
            if service_key:
                headers = {"Authorization": f"Bearer {service_key}", "apikey": service_key}
                with httpx.Client(timeout=3.0) as client:
                    res = client.delete(
                        f"{supabase_url}/storage/v1/object/{self.bucket_name}/{filename}",
                        headers=headers,
                    )
                    if res.status_code in (200, 204):
                        success = True
        except Exception:
            pass
        return success


MinioClient = StorageClient
minio_client = StorageClient()


async def delete_live_class_recordings_from_storage(sb, live_class_id: str):
    try:
        recs_res = await sb.table("live_class_recordings").select("recording_url, storage_key").eq("live_class_id", live_class_id).aexecute()
        for rec in (recs_res.data or []):
            skey = (rec.get("storage_key") or "").strip()
            if skey:
                minio_client.delete_file(skey)
            recording_url = rec.get("recording_url") or ""
            for marker in ("/live-classes/", f"/{minio_client.bucket_name}/"):
                if marker in recording_url:
                    minio_client.delete_file(recording_url.split(marker)[-1])
    except Exception as e:
        print(f"[MinIO Cleanup] Failed to cleanup recordings for class {live_class_id}: {e}", flush=True)


async def cleanup_orphaned_recordings_from_storage():
    try:
        from app.services.supabase_client import get_supabase
        from datetime import datetime, timezone, timedelta

        if not minio_client.s3:
            print("[MinIO Cleanup] MinIO client unconfigured; skipping orphan sweep.", flush=True)
            return

        contents = []
        try:
            paginator = minio_client.s3.get_paginator("list_objects_v2")
            for page in paginator.paginate(Bucket=minio_client.bucket_name):
                contents.extend(page.get("Contents", []))
        except Exception as e:
            print(f"[MinIO Cleanup] S3 list_objects warning: {e}", flush=True)
            return

        if not contents:
            return

        sb = get_supabase()
        all_active = set()
        page_size = 1000
        offset = 0
        while True:
            rec_res = await sb.table("live_class_recordings").select("recording_url, storage_key").range(offset, offset + page_size - 1).aexecute()
            batch = rec_res.data or []
            for r in batch:
                for col in ("recording_url", "storage_key"):
                    val = str(r.get(col) or "").strip()
                    if val:
                        all_active.add(val)
                        all_active.add(val.split("?", 1)[0].rsplit("/", 1)[-1])
            if len(batch) < page_size:
                break
            offset += page_size

        offset = 0
        while True:
            lc_res = await sb.table("live_classes").select("recording_url").range(offset, offset + page_size - 1).aexecute()
            batch = lc_res.data or []
            for r in batch:
                val = str(r.get("recording_url") or "").strip()
                if val:
                    all_active.add(val)
                    all_active.add(val.split("?", 1)[0].rsplit("/", 1)[-1])
            if len(batch) < page_size:
                break
            offset += page_size

        deleted_count = 0
        now = datetime.now(timezone.utc)
        for obj in contents:
            key = obj.get("Key") or ""
            if key.endswith(".mp4"):
                last_modified = obj.get("LastModified")
                if last_modified and (now - last_modified < timedelta(hours=1)):
                    continue
                base_name = key.rsplit("/", 1)[-1]
                if key not in all_active and base_name not in all_active:
                    minio_client.delete_file(key)
                    deleted_count += 1
        print(f"[MinIO Cleanup] Completed. Purged {deleted_count} orphaned egress files.", flush=True)
    except Exception as e:
        print(f"[MinIO Cleanup] Error: {e}", flush=True)
