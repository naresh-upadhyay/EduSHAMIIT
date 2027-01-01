#!/usr/bin/env bash
set -euo pipefail

if [ -z "${VPS_HOST:-}" ]; then
  echo "VPS_HOST secret missing!"
  exit 1
fi

ls -lh edushamiit-admin-web-dist.tar.gz edushamiit-partners-web-dist.tar.gz
test -s edushamiit-admin-web-dist.tar.gz
test -s edushamiit-partners-web-dist.tar.gz

VPS_IPV4=$(getent ahostsv4 "$VPS_HOST" 2>/dev/null | awk '{print $1; exit}' || true)
TARGET_HOST="${VPS_IPV4:-$VPS_HOST}"
mkdir -p ~/.ssh

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "ssh_unreachable=false"
    echo "deployed=false"
  } >> "$GITHUB_OUTPUT"
fi

if [ "$TARGET_HOST" = "187.127.158.6" ]; then
  echo "187.127.158.6 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA9JXaqglmqtpCrsKSePZ53+kqP9shNoramlFVsUd8JL" >> ~/.ssh/known_hosts
fi

# Cooldown after backend job (or previous runner) clears any VPS SSH rate-limit window,
# then verify reachability using both TCP pre-flight and authenticated SSH probe.
if [ "${IS_FALLBACK:-0}" = "1" ]; then
  sleep 30
  MAX_PROBES=7
else
  sleep 15
  MAX_PROBES=5
fi

TCP_OK=0
for probe in $(seq 1 "$MAX_PROBES"); do
  if timeout 15 bash -c "</dev/tcp/$TARGET_HOST/22" 2>/dev/null; then
    TCP_OK=1
    break
  fi
  if [ -s ~/.ssh/known_hosts ] && ssh -4 -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes "root@$TARGET_HOST" true >/dev/null 2>&1; then
    TCP_OK=1
    break
  fi
  echo "TCP port 22 pre-flight timed out ($probe/$MAX_PROBES) from this runner..."
  sleep $((probe * 8 + 4))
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
    ssh-keyscan -4 -T 5 -t ed25519 -H "$TARGET_HOST" >> ~/.ssh/known_hosts 2>/dev/null || true
    if [ -s ~/.ssh/known_hosts ]; then break; fi
    sleep 3
  done
fi
test -s ~/.ssh/known_hosts || { echo "ssh-keyscan failed to obtain host key"; exit 1; }

CM_SOCK="/tmp/cm-edu-3a-$$"
SSH_OPTS="-4 -o BatchMode=yes -o ConnectTimeout=25 -o StrictHostKeyChecking=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=6 -o ControlMaster=auto -o ControlPersist=300 -o ControlPath=${CM_SOCK}"
cleanup() {
  ssh -O exit -o "ControlPath=${CM_SOCK}" "root@$TARGET_HOST" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo ">>> Streaming admin web bundle cleanly..."
ADMIN_OK=0
for attempt in 1 2 3; do
  if cat edushamiit-admin-web-dist.tar.gz | ssh $SSH_OPTS "root@$TARGET_HOST" '
    set -e
    cd /root/app/volumes/web
    rm -rf admin_next
    mkdir -p admin_next
    tar -xzf - -C admin_next
    test -s admin_next/index.html
    test -s admin_next/main.dart.js
    test -s admin_next/flutter_bootstrap.js
    MISSING=0
    TOTAL_PARTS=0
    for p in $(grep -oE "main\.dart\.js_[0-9]+\.part\.js" admin_next/main.dart.js | sort -u); do
      TOTAL_PARTS=$((TOTAL_PARTS + 1))
      if [ ! -s "admin_next/$p" ]; then
        echo "MISSING_ADMIN_CHUNK: $p" >&2
        MISSING=$((MISSING + 1))
      fi
    done
    test "$MISSING" -eq 0
    echo "VERIFIED_ADMIN_CHUNKS=$TOTAL_PARTS"
    touch /root/app/.ui_swap_active
    rm -rf admin_previous
    if [ -d admin ]; then mv admin admin_previous; fi
    mv admin_next admin
  ' >admin_swap.log 2>&1; then
    cat admin_swap.log
    ADMIN_OK=1
    break
  fi
  cat admin_swap.log
  echo "Retrying admin web bundle SSH stream ($attempt/3)..."
  sleep 5
done
if [ "$ADMIN_OK" != "1" ]; then
  ERR_MSG=$(tail -n 20 admin_swap.log | tr '\r' ' ' | sed ':a;N;$!ba;s/\n/%0A/g' | cut -c1-1200)
  echo "::error::EduSHAMIIT admin swap failed: $ERR_MSG"
  exit 1
fi

echo ">>> Streaming partners web bundle cleanly..."
PARTNERS_OK=0
for attempt in 1 2 3; do
  if cat edushamiit-partners-web-dist.tar.gz | ssh $SSH_OPTS "root@$TARGET_HOST" '
    set -e
    cd /root/app/volumes/web
    rm -rf partners_next
    mkdir -p partners_next
    tar -xzf - -C partners_next
    test -s partners_next/index.html
    test -s partners_next/main.dart.js
    test -s partners_next/flutter_bootstrap.js
    MISSING=0
    TOTAL_PARTS=0
    for p in $(grep -oE "main\.dart\.js_[0-9]+\.part\.js" partners_next/main.dart.js | sort -u); do
      TOTAL_PARTS=$((TOTAL_PARTS + 1))
      if [ ! -s "partners_next/$p" ]; then
        echo "MISSING_PARTNERS_CHUNK: $p" >&2
        MISSING=$((MISSING + 1))
      fi
    done
    test "$MISSING" -eq 0
    echo "VERIFIED_PARTNERS_CHUNKS=$TOTAL_PARTS"
    rm -rf partners_previous
    if [ -d partners ]; then mv partners partners_previous; fi
    mv partners_next partners
  ' >partners_swap.log 2>&1; then
    cat partners_swap.log
    PARTNERS_OK=1
    break
  fi
  cat partners_swap.log
  echo "Retrying partners web bundle SSH stream ($attempt/3)..."
  sleep 5
done
if [ "$PARTNERS_OK" != "1" ]; then
  ERR_MSG=$(tail -n 20 partners_swap.log | tr '\r' ' ' | sed ':a;N;$!ba;s/\n/%0A/g' | cut -c1-1200)
  echo "::error::EduSHAMIIT partners swap failed: $ERR_MSG"
  exit 1
fi

echo ">>> Recreating edushamiit-nginx & verifying HTTP 200 on Admin + Partners edges..."
ssh $SSH_OPTS "root@$TARGET_HOST" '
  set -e
  cd /root/app
  docker compose up -d --force-recreate --no-deps nginx
  READY=0
  for i in $(seq 1 15); do
    if curl -fsSI --max-time 5 http://127.0.0.1:8082/ | grep -q "200" \
      && curl -fsSI --max-time 5 http://127.0.0.1:8082/main.dart.js | grep -q "200" \
      && curl -fsS --max-time 5 http://127.0.0.1:8082/api/health | grep -q "healthy" \
      && curl -fsSI --max-time 5 http://127.0.0.1:8085/ | grep -q "200" \
      && curl -fsSI --max-time 5 http://127.0.0.1:8085/main.dart.js | grep -q "200"; then
      READY=1
      break
    fi
    sleep 2
  done
  if [ "$READY" != "1" ]; then
    curl -s -o /dev/null -w "8082/ -> %{http_code}\n" http://127.0.0.1:8082/ || true
    curl -s -o /dev/null -w "8082/api/health -> %{http_code}\n" http://127.0.0.1:8082/api/health || true
    curl -s -o /dev/null -w "8085/ -> %{http_code}\n" http://127.0.0.1:8085/ || true
    docker logs --tail 50 edushamiit-nginx || true
    exit 1
  fi
  rm -f /root/app/.ui_swap_active
  echo "EDUSHAMIIT_UI_AND_GATEWAY_E2E_VERIFIED"
'

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "deployed=true" >> "$GITHUB_OUTPUT"
fi
