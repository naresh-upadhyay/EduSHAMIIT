#!/bin/sh

# Start the optional health check server in the background if present
if [ -f /health.py ]; then
  python3 /health.py &
fi

# Default keys
API_KEY="${LIVEKIT_API_KEY:-devkey}"
API_SECRET="${LIVEKIT_API_SECRET:-secretkey_edushamiit_livekit_2026_secure}"

# Defaults for Redis
REDIS_HOST="${REDIS_HOST:-redis}"
REDIS_PORT="${REDIS_PORT:-6379}"
REDIS_PASSWORD="${REDIS_PASSWORD:-redis_password_2026}"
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
ws_url: "${LIVEKIT_WS_URL:-ws://livekit:7882}"
health_port: ${EGRESS_HEALTH_PORT:-7980}
insecure: ${LIVEKIT_INSECURE:-true}
log_level: "${EGRESS_LOG_LEVEL:-info}"
enable_chrome_sandbox: false
template_base: "${TEMPLATE_BASE:-http://localhost:7980}"

cpu_cost:
  room_composite_cpu_cost: ${EGRESS_CPU_COST:-3.0}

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
  access_key: "${S3_ACCESS_KEY:-${AWS_ACCESS_KEY_ID:-625729a08b95bf1b7ff351a663f3a23c}}"
  secret: "${S3_SECRET:-${AWS_SECRET_ACCESS_KEY:-850181e4652dd023b7a98c58ae0d2d34bd487ee0cc3254aed6eda37307425907}}"
  region: "${S3_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}"
  endpoint: "${S3_ENDPOINT:-http://storage:5000/s3}"
  bucket: "${S3_BUCKET:-${AWS_BUCKET:-live-classes}}"
  force_path_style: true
EOF
fi

echo "Starting LiveKit Egress Service..."
exec egress --config /tmp/egress.yaml
