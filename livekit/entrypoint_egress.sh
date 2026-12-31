#!/bin/sh

# Start the optional health check server in the background if present
if [ -f /health.py ]; then
  python3 /health.py &
fi

# Default keys
API_KEY="${LIVEKIT_API_KEY:-devkey}"
API_SECRET="${LIVEKIT_API_SECRET:-}"
if [ -z "$API_SECRET" ]; then
  echo "ERROR: LIVEKIT_API_SECRET must be set" >&2
  exit 1
fi

# Defaults for Redis
REDIS_HOST="${REDIS_HOST:-redis}"
REDIS_PORT="${REDIS_PORT:-6379}"
REDIS_PASSWORD="${REDIS_PASSWORD:-}"
IS_TLS="false"

# Parse Redis URL if provided
if [ ! -z "$REDIS_URL" ]; then
  case "$REDIS_URL" in
    rediss://*)
      IS_TLS="true"
      ;;
  esac

  # Strip prefix
  REDIS_CLEAN="${REDIS_URL#*://}"
  
  # If there is a password (contains '@')
  case "$REDIS_CLEAN" in
    *@*)
      REDIS_AUTH="${REDIS_CLEAN%%@*}"
      REDIS_HOST_PORT="${REDIS_CLEAN#*@}"
      
      # Extract password (everything after ':')
      case "$REDIS_AUTH" in
        *:*)
          REDIS_PASSWORD="${REDIS_AUTH#*:}"
          ;;
        *)
          REDIS_PASSWORD="$REDIS_AUTH"
          ;;
      esac
      ;;
    *)
      REDIS_HOST_PORT="$REDIS_CLEAN"
      REDIS_PASSWORD=""
      ;;
  esac
  
  # Extract host and port
  case "$REDIS_HOST_PORT" in
    *:*)
      REDIS_HOST="${REDIS_HOST_PORT%%:*}"
      REDIS_PORT="${REDIS_HOST_PORT#*:}"
      ;;
    *)
      REDIS_HOST="$REDIS_HOST_PORT"
      REDIS_PORT="6379"
      ;;
  esac
fi

# Write dynamic egress config in writable /tmp
cat <<EOF > /tmp/egress.yaml
api_key: "${API_KEY}"
api_secret: "${API_SECRET}"
ws_url: "${LIVEKIT_WS_URL:-ws://livekit:7880}"
health_port: ${EGRESS_HEALTH_PORT:-7980}
insecure: ${LIVEKIT_INSECURE:-true}
log_level: "${EGRESS_LOG_LEVEL:-info}"
enable_chrome_sandbox: false
template_base: "${TEMPLATE_BASE:-http://localhost:7980}"

cpu_cost:
  room_composite_cpu_cost: ${EGRESS_CPU_COST:-1.5}

chrome_extra_args:
  - "--no-sandbox"
  - "--disable-setuid-sandbox"
  - "--disable-extensions"
  - "--disable-gpu"
  - "--use-gl=swiftshader"
  - "--disable-dev-shm-usage"
  - "--autoplay-policy=no-user-gesture-required"
  - "--disable-background-timer-throttling"
  - "--disable-renderer-backgrounding"
  - "--disable-backgrounding-occluded-windows"
  - "--disable-ipc-flooding-protection"
EOF

if [ ! -z "$REDIS_PASSWORD" ]; then
cat <<EOF >> /tmp/egress.yaml
redis:
  address: "${REDIS_HOST}:${REDIS_PORT}"
  password: "${REDIS_PASSWORD}"
EOF
else
cat <<EOF >> /tmp/egress.yaml
redis:
  address: "${REDIS_HOST}:${REDIS_PORT}"
EOF
fi

if [ "$IS_TLS" = "true" ]; then
cat <<EOF >> /tmp/egress.yaml
  use_tls: true
  tls:
    enabled: true
EOF
fi

# Add S3 storage settings if configured
if [ ! -z "$S3_BUCKET" ] || [ ! -z "$AWS_BUCKET" ]; then
cat <<EOF >> /tmp/egress.yaml
s3:
  access_key: "${S3_ACCESS_KEY:-${MINIO_ACCESS_KEY:-${MINIO_ROOT_USER:-${AWS_ACCESS_KEY_ID:-}}}}"
  secret: "${S3_SECRET:-${S3_SECRET_KEY:-${MINIO_SECRET_KEY:-${MINIO_ROOT_PASSWORD:-${AWS_SECRET_ACCESS_KEY:-}}}}}"
  region: "${S3_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}"
  endpoint: "${S3_ENDPOINT:-${MINIO_ENDPOINT:-http://minio:9000}}"
  bucket: "${S3_BUCKET:-${MINIO_BUCKET:-${AWS_BUCKET:-live-class-recordings}}}"
  force_path_style: true
EOF
fi

# Clean tmp and initialize PulseAudio required by Chromium/GStreamer egress pipeline
rm -rf /home/egress/tmp/* /var/run/pulse /var/lib/pulse /home/egress/.config/pulse /home/egress/.cache/xdgr/pulse
pulseaudio -D --exit-idle-time=-1 --disallow-exit

echo "Starting LiveKit Egress Service..."
exec egress --config /tmp/egress.yaml
