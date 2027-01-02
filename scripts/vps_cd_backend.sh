#!/usr/bin/env bash
set -euo pipefail
cd /root/app

export NGINX_SSL_CERT_PATH="${NGINX_SSL_CERT_PATH:-/home/user/conf/web/eduapi.shamiit.com/ssl/eduapi.shamiit.com.pem}"
export NGINX_SSL_KEY_PATH="${NGINX_SSL_KEY_PATH:-/home/user/conf/web/eduapi.shamiit.com/ssl/eduapi.shamiit.com.key}"

mkdir -p /root/app/volumes/web/admin /root/app/volumes/web/partners /root/app/volumes/assets/nginx_domains
if [ ! -f /root/app/volumes/assets/nginx_domains/portal_map.conf ]; then
  echo "default /usr/share/nginx/html/admin;" > /root/app/volumes/assets/nginx_domains/portal_map.conf
fi

if [ -f /root/app/.env ]; then
  python3 - <<'PYEOF'
from pathlib import Path
env_path = Path('/root/app/.env')
blocked = {'edu.shamiit.com', 'academic.shamiit.com', 'partners.shamiit.com', 'platform.shamiit.com'}
lines = env_path.read_text().splitlines()
out = []
changed = False
for line in lines:
    if line.startswith(('PARTNER_PORTAL_HOSTS=', 'PLATFORM_UI_HOSTS=', 'PLATFORM_HOSTNAMES=')):
        k, v = line.split('=', 1)
        kept = [h.strip() for h in v.split(',') if h.strip() and h.strip().lower() not in blocked]
        new_line = f"{k}={','.join(kept)}"
        if new_line != line:
            changed = True
        out.append(new_line)
    else:
        out.append(line)
if changed:
    env_path.write_text('\n'.join(out) + '\n')
    print('Scrubbed stale generic portal hostnames from /root/app/.env')
PYEOF
  if ! grep -q "^APP_SECRET_KEY=" /root/app/.env || grep -qE "^APP_SECRET_KEY=\"?(eduSHAMIIT-secret-key-2026)?\"?$" /root/app/.env; then
    NEW_APP_SECRET=$(openssl rand -hex 32 2>/dev/null || python3 -c "import secrets; print(secrets.token_hex(32))")
    sed -i "/^APP_SECRET_KEY=/d" /root/app/.env
    echo "APP_SECRET_KEY=${NEW_APP_SECRET}" >> /root/app/.env
  fi
  if ! grep -q "^JWT_SECRET=" /root/app/.env; then
    SUPA_JWT=$(grep "^SUPABASE_JWT_SECRET=" /root/app/.env | head -n1 | cut -d= -f2-)
    if [ -n "$SUPA_JWT" ]; then
      echo "JWT_SECRET=${SUPA_JWT}" >> /root/app/.env
    fi
  fi
  python3 - <<'PYEOF'
import os, secrets, subprocess
from pathlib import Path

env_path = Path('/root/app/.env')
lines = env_path.read_text(encoding='utf-8').splitlines()
existing = {}
for l in lines:
    s = l.strip()
    if s and not s.startswith('#') and '=' in s:
        k, v = s.split('=', 1)
        existing[k.strip()] = v.strip()

def inspect_env(container: str, key: str) -> str | None:
    try:
        r = subprocess.run(
            ['docker', 'inspect', container, '--format', '{{range .Config.Env}}{{println .}}{{end}}'],
            capture_output=True, text=True, timeout=5, check=False
        )
        if r.returncode != 0:
            return None
        for ln in r.stdout.splitlines():
            if ln.startswith(key + '='):
                val = ln.split('=', 1)[1].strip()
                if val:
                    return val
    except Exception:
        return None
    return None

additions = []
if not existing.get('MINIO_ACCESS_KEY'):
    additions.append('MINIO_ACCESS_KEY=' + (inspect_env('edushamiit-minio', 'MINIO_ROOT_USER') or ('edu_minio_' + secrets.token_hex(6))))
if not existing.get('MINIO_SECRET_KEY'):
    additions.append('MINIO_SECRET_KEY=' + (inspect_env('edushamiit-minio', 'MINIO_ROOT_PASSWORD') or secrets.token_hex(24)))
if not existing.get('LIVEKIT_API_KEY'):
    additions.append('LIVEKIT_API_KEY=' + (inspect_env('edushamiit-api', 'LIVEKIT_API_KEY') or ('lk_' + secrets.token_hex(8))))
if not existing.get('LIVEKIT_API_SECRET'):
    additions.append('LIVEKIT_API_SECRET=' + (inspect_env('edushamiit-api', 'LIVEKIT_API_SECRET') or secrets.token_hex(24)))
if not existing.get('COTURN_SECRET'):
    additions.append('COTURN_SECRET=' + (inspect_env('edushamiit-api', 'COTURN_SECRET') or secrets.token_hex(24)))

if additions:
    added_keys = {item.split('=', 1)[0] for item in additions}
    kept = [
        ln for ln in lines
        if not (('=' in ln) and ln.split('=', 1)[0].strip() in added_keys and not ln.split('=', 1)[1].strip())
    ]
    with env_path.open('w', encoding='utf-8') as fh:
        if kept:
            fh.write('\n'.join(kept).rstrip('\n') + '\n')
        fh.write('\n'.join(additions) + '\n')
    os.chmod(env_path, 0o600)
    print(f'Backfilled {len(additions)} missing required EduSHAMIIT .env variable(s)')
PYEOF
fi

echo ">>> Applying pending EduSHAMIIT database migrations BEFORE switching API traffic..."
if docker ps -a --format '{{.Names}}' | grep -q '^edushamiit-api$'; then
  docker cp /root/app/run_migrations.py edushamiit-api:/app/run_migrations.py
  docker exec edushamiit-api rm -rf "/app/EduSHAMIIT Database"
  docker cp "/root/app/EduSHAMIIT Database" edushamiit-api:/app/
  if [ -n "${VPS_DATABASE_URL:-}" ]; then
    docker exec -e DATABASE_URL="$VPS_DATABASE_URL" edushamiit-api python3 /app/run_migrations.py
  else
    docker exec edushamiit-api sh -c 'DATABASE_URL="${DIRECT_DATABASE_URL:-$DATABASE_URL}" python3 /app/run_migrations.py'
  fi
fi

echo ">>> Starting/updating EduSHAMIIT backend & Supabase services without building on VPS..."
docker compose up -d --no-build --remove-orphans
docker rm -f supabase-studio supabase-meta realtime-dev.supabase-realtime >/dev/null 2>&1 || true

echo ">>> Waiting for edushamiit-api /health (up to 90s)..."
API_READY=0
for i in $(seq 1 45); do
  if docker exec edushamiit-api curl -fsS --max-time 3 http://127.0.0.1:8000/health | grep -q "healthy"; then
    API_READY=1
    break
  fi
  sleep 2
done
if [ "$API_READY" != "1" ]; then
  echo "ERROR: edushamiit-api failed /health check"
  docker logs --tail 100 edushamiit-api || true
  exit 1
fi

# Ensure mounted /app/assets/public_ui also receives baked-in public website PNGs
mkdir -p /root/app/volumes/assets/public_ui
docker cp edushamiit-api:/app/static_public_ui/. /root/app/volumes/assets/public_ui/ >/dev/null 2>&1 || true

echo ">>> Validating nginx config before recreate..."
if docker ps --format '{{.Names}}' | grep -q '^edushamiit-nginx$'; then
  docker exec edushamiit-nginx nginx -t
fi

echo ">>> Recreating edushamiit-nginx & verifying gateway /api/health..."
docker compose up -d --force-recreate --no-deps nginx
NGINX_READY=0
for i in $(seq 1 15); do
  if curl -fsS --max-time 5 http://127.0.0.1:8082/api/health | grep -q "healthy"; then
    NGINX_READY=1
    break
  fi
  sleep 2
done
if [ "$NGINX_READY" != "1" ]; then
  docker logs --tail 50 edushamiit-nginx || true
  exit 1
fi

echo ">>> Ensuring migrations are reconciled post-start (idempotent)..."
docker cp /root/app/run_migrations.py edushamiit-api:/app/run_migrations.py
docker exec edushamiit-api rm -rf "/app/EduSHAMIIT Database"
docker cp "/root/app/EduSHAMIIT Database" edushamiit-api:/app/
if [ -n "${VPS_DATABASE_URL:-}" ]; then
  docker exec -e DATABASE_URL="$VPS_DATABASE_URL" edushamiit-api python3 /app/run_migrations.py
else
  docker exec edushamiit-api sh -c 'DATABASE_URL="${DIRECT_DATABASE_URL:-$DATABASE_URL}" python3 /app/run_migrations.py'
fi

echo ">>> Refreshing domain cache & syncing Nginx portal_map.conf ..."
docker exec edushamiit-api python3 -c "from app.services.domain_service import invalidate_domain_cache, sync_nginx_portal_map_sync; invalidate_domain_cache(); print('portal_map_synced=', sync_nginx_portal_map_sync())" || true

docker image prune -f >/dev/null 2>&1 || true
echo "EDUSHAMIIT_BACKEND_DEPLOY_OK"
