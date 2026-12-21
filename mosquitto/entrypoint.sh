#!/bin/sh
set -e
mkdir -p /mosquitto/data /mosquitto/log /mosquitto/config
CONF="/tmp/mosquitto.conf"
cat <<EOF > "$CONF"
listener 1883
protocol mqtt
listener 9001
protocol websockets
persistence true
persistence_location /mosquitto/data/
log_dest stdout
max_connections -1
EOF

MQTT_EFFECTIVE_USER="${MQTT_USER:-${MQTT_BROKER_USERNAME:-}}"
MQTT_EFFECTIVE_PASS="${MQTT_PASS:-${MQTT_BROKER_PASSWORD:-}}"
if [ -n "$MQTT_EFFECTIVE_USER" ] && [ -n "$MQTT_EFFECTIVE_PASS" ]; then
  rm -f /tmp/mosquitto.pwfile
  mosquitto_passwd -b -c /tmp/mosquitto.pwfile "$MQTT_EFFECTIVE_USER" "$MQTT_EFFECTIVE_PASS"
  chown mosquitto:mosquitto /tmp/mosquitto.pwfile 2>/dev/null || true
  chmod 0640 /tmp/mosquitto.pwfile
  cat <<EOF >> "$CONF"
allow_anonymous false
password_file /tmp/mosquitto.pwfile
EOF
else
  echo "ERROR: MQTT credentials missing; refusing anonymous broker startup unless MQTT_ALLOW_ANONYMOUS=true" >&2
  if [ "${MQTT_ALLOW_ANONYMOUS:-false}" = "true" ]; then
    echo "allow_anonymous true" >> "$CONF"
  else
    exit 1
  fi
fi

exec /usr/sbin/mosquitto -c "$CONF"
