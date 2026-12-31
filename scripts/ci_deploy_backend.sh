#!/usr/bin/env bash
set -euo pipefail

if [ -z "${VPS_HOST:-}" ]; then
  echo "VPS_HOST secret missing!"
  exit 1
fi

VPS_IPV4=$(getent ahostsv4 "$VPS_HOST" 2>/dev/null | awk '{print $1; exit}' || true)
TARGET_HOST="${VPS_IPV4:-$VPS_HOST}"
echo "Resolved TARGET_HOST=${TARGET_HOST} (from VPS_HOST=${VPS_HOST})"
mkdir -p ~/.ssh

# Pre-flight TCP :22 check so an Azure runner on a blackholed route hands off cleanly
# to the fallback runner job without marking the workflow failed.
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "ssh_unreachable=false"
    echo "deployed=false"
  } >> "$GITHUB_OUTPUT"
fi

if [ "$TARGET_HOST" = "187.127.158.6" ]; then
  echo "187.127.158.6 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA9JXaqglmqtpCrsKSePZ53+kqP9shNoramlFVsUd8JL" >> ~/.ssh/known_hosts
fi

MAX_PROBES=4
if [ "${IS_FALLBACK:-0}" = "1" ]; then
  MAX_PROBES=6
  sleep 10
fi

TCP_OK=0
for probe in $(seq 1 "$MAX_PROBES"); do
  if timeout 15 bash -c "</dev/tcp/$TARGET_HOST/22" 2>/dev/null; then
    TCP_OK=1
    break
  fi
  if [ -s ~/.ssh/known_hosts ] && ssh -4 -o BatchMode=yes -o ConnectTimeout=12 -o StrictHostKeyChecking=yes "root@$TARGET_HOST" true >/dev/null 2>&1; then
    TCP_OK=1
    break
  fi
  echo "TCP port 22 pre-flight timed out ($probe/$MAX_PROBES) from this runner..."
  sleep 8
done

if [ "$TCP_OK" != "1" ]; then
  if [ "${IS_FALLBACK:-0}" = "1" ]; then
    echo "::error::Port 22 unreachable from fallback runner VM."
    exit 1
  fi
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    {
      echo "ssh_unreachable=true"
      echo "deployed=false"
    } >> "$GITHUB_OUTPUT"
  fi
  echo "::warning::Port 22 unreachable from primary runner VM; handing off cleanly to fallback runner."
  exit 0
fi

if [ ! -s ~/.ssh/known_hosts ]; then
  for attempt in 1 2 3; do
    ssh-keyscan -4 -T 5 -t ed25519 -H "$TARGET_HOST" >> ~/.ssh/known_hosts 2>/tmp/keyscan.err || true
    if [ -s ~/.ssh/known_hosts ]; then break; fi
    sleep 3
  done
fi
test -s ~/.ssh/known_hosts || { cat /tmp/keyscan.err 2>/dev/null || true; echo "ssh-keyscan failed to obtain host key"; exit 1; }

CM_SOCK="/tmp/cm-edu-2a-$$"
SSH_OPTS="-4 -o BatchMode=yes -o ConnectTimeout=25 -o StrictHostKeyChecking=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=6 -o ControlMaster=auto -o ControlPersist=300 -o ControlPath=${CM_SOCK}"
cleanup() {
  ssh -O exit -o "ControlPath=${CM_SOCK}" "root@$TARGET_HOST" >/dev/null 2>&1 || true
}
trap cleanup EXIT

run_ssh_retry() {
  local desc="$1"
  shift
  for attempt in 1 2 3; do
    echo ">>> $desc (attempt $attempt/3)..."
    if "$@" 2>/tmp/ssh_step.err; then
      return 0
    fi
    cat /tmp/ssh_step.err
    echo "SSH step failed ($desc), retrying in 5s..."
    sleep 5
  done
  ERR_OUT=$(tail -n 12 /tmp/ssh_step.err /tmp/keyscan.err 2>/dev/null | tr '\r' ' ' | sed ':a;N;$!ba;s/\n/ | /g' | cut -c1-1000)
  echo "::error::EduSHAMIIT 2A_FAILED ($desc) on $TARGET_HOST: $ERR_OUT"
  return 1
}

run_ssh_retry "Preparing VPS directory & taking pre-deploy rollback snapshot" \
  ssh $SSH_OPTS "root@$TARGET_HOST" '
    set -e
    mkdir -p /root/app/.prev_cfg/backend_app /root/app/volumes/web/admin /root/app/volumes/web/partners /root/app/volumes/assets/nginx_domains /root/app/volumes/seo_cache
    chmod 0755 /root/app/volumes/seo_cache || true
    if [ -f /root/app/docker-compose.yml ]; then
      cp /root/app/docker-compose.yml /root/app/.prev_cfg/docker-compose.yml
    fi
    if [ -d "/root/app/EduSHAMIIT Backend/backend/app" ]; then
      rm -rf /root/app/.prev_cfg/backend_app/*
      cp -a "/root/app/EduSHAMIIT Backend/backend/app/." /root/app/.prev_cfg/backend_app/
    fi
    if docker image inspect nehanareshupadhyay/erpshamiit:latest >/dev/null 2>&1; then
      docker tag nehanareshupadhyay/erpshamiit:latest nehanareshupadhyay/erpshamiit:previous
      echo "Tagged running erpshamiit:latest -> :previous for instant rollback"
    fi
    touch /root/app/.backend_deploy_active
  '

for attempt in 1 2 3; do
  echo ">>> Streaming infra manifests & staging atomically (attempt $attempt/3)..."
  if cat edushamiit-infra-manifests.tar.gz | ssh $SSH_OPTS "root@$TARGET_HOST" '
    set -e
    STAGE=/root/app/.deploy_stage_$$
    rm -rf "$STAGE"
    mkdir -p "$STAGE"
    tar -xzf - -C "$STAGE"
    find "$STAGE" -type f -name "*.sh" -exec chmod +x {} +
    find "$STAGE" -type f \( -name "*.sh" -o -name "*.exs" -o -name "*.sql" -o -name "*.conf" -o -name "*.yml" -o -name "*.yaml" \) -exec sed -i "s/\r$//" {} +
    for d in "EduSHAMIIT Database" "EduSHAMIIT Backend" nginx infrastructure livekit scripts; do
      if [ -e "$STAGE/$d" ]; then
        rm -rf "/root/app/$d"
        mv "$STAGE/$d" "/root/app/$d"
      fi
    done
    # Copy top-level files (docker-compose.yml, run_migrations.py, etc.) without touching volumes/
    find "$STAGE" -maxdepth 1 -type f -exec mv -f {} /root/app/ \;
    rm -rf "$STAGE"
  '; then
    break
  fi
  [ "$attempt" -eq 3 ] && exit 1
  sleep 5
done

for attempt in 1 2 3; do
  echo ">>> Streaming pre-built edushamiit-api Docker image into VPS Docker daemon (attempt $attempt/3)..."
  if gunzip -c edushamiit-api-image.tar.gz | ssh $SSH_OPTS "root@$TARGET_HOST" 'docker load'; then
    break
  fi
  [ "$attempt" -eq 3 ] && exit 1
  sleep 5
done

ESCAPED_DB_URL=$(printf '%q' "${VPS_DATABASE_URL:-}")
run_ssh_retry "Running VPS backend deploy & DB migration script" \
  ssh $SSH_OPTS "root@$TARGET_HOST" "VPS_DATABASE_URL=${ESCAPED_DB_URL} bash /root/app/scripts/vps_cd_backend.sh && rm -f /root/app/.backend_deploy_active"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "deployed=true" >> "$GITHUB_OUTPUT"
fi
