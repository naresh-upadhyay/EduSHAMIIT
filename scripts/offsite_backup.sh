#!/usr/bin/env bash
set -euo pipefail

# Encrypted Off-Site Disaster Recovery Backup for EduSHAMIIT PostgreSQL + MinIO Recordings

TIMESTAMP="$(date -u +%Y%m%d_%H%M%SZ)"
WORK_DIR="${BACKUP_WORK_DIR:-/tmp/edushamiit_backup_${TIMESTAMP}}"
DB_CONTAINER="${DB_CONTAINER:-supabase-db}"
DB_USER="${DB_USER:-supabase_admin}"
DB_NAME="${DB_NAME:-postgres}"
MINIO_CONTAINER="${MINIO_CONTAINER:-edushamiit-minio}"
DETECTED_MINIO_VOL="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' "${MINIO_CONTAINER}" 2>/dev/null || true)"
MINIO_VOLUME="${MINIO_VOLUME:-${DETECTED_MINIO_VOL:-edushamiit_minio_data}}"
PASSPHRASE="${BACKUP_PASSPHRASE:?BACKUP_PASSPHRASE is required for encrypted backups}"

mkdir -p "${WORK_DIR}"
trap 'rm -rf "${WORK_DIR}"' EXIT

echo "[DR] Dumping PostgreSQL from ${DB_CONTAINER}..."
docker exec -i "${DB_CONTAINER}" pg_dump -U "${DB_USER}" -d "${DB_NAME}" -Fc > "${WORK_DIR}/pg_${TIMESTAMP}.dump"

echo "[DR] Encrypting database dump..."
openssl enc -aes-256-cbc -pbkdf2 -salt -in "${WORK_DIR}/pg_${TIMESTAMP}.dump" \
  -out "${WORK_DIR}/pg_${TIMESTAMP}.dump.enc" -pass env:BACKUP_PASSPHRASE
rm -f "${WORK_DIR}/pg_${TIMESTAMP}.dump"

echo "[DR] Archiving MinIO volume ${MINIO_VOLUME}..."
docker run --rm -v "${MINIO_VOLUME}:/data:ro" -v "${WORK_DIR}:/out" alpine:3.20 \
  tar -czf "/out/minio_${TIMESTAMP}.tar.gz" -C /data .
openssl enc -aes-256-cbc -pbkdf2 -salt -in "${WORK_DIR}/minio_${TIMESTAMP}.tar.gz" \
  -out "${WORK_DIR}/minio_${TIMESTAMP}.tar.gz.enc" -pass env:BACKUP_PASSPHRASE
rm -f "${WORK_DIR}/minio_${TIMESTAMP}.tar.gz"

sha256sum "${WORK_DIR}"/*.enc > "${WORK_DIR}/SHA256SUMS"

if [[ -n "${OFFSITE_S3_BUCKET:-}" ]]; then
  aws s3 sync "${WORK_DIR}" "s3://${OFFSITE_S3_BUCKET}/${TIMESTAMP}/" --only-show-errors
elif [[ -n "${OFFSITE_RSYNC_TARGET:-}" ]]; then
  rsync -az --chmod=F600 "${WORK_DIR}/" "${OFFSITE_RSYNC_TARGET}/${TIMESTAMP}/"
else
  echo "[DR] WARNING: No OFFSITE_S3_BUCKET or OFFSITE_RSYNC_TARGET set; keeping local archives in ${WORK_DIR}."
  trap - EXIT
fi

echo "[DR] Encrypted off-site backup complete (${TIMESTAMP})."
