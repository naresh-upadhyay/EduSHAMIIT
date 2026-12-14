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

if [ -n "${MQTT_USER:-}" ] && [ -n "${MQTT_PASS:-}" ]; then
  mosquitto_passwd -b -c /tmp/mosquitto.pwfile "$MQTT_USER" "$MQTT_PASS"
  cat <<EOF >> "$CONF"
allow_anonymous false
password_file /tmp/mosquitto.pwfile
EOF
else
  echo "allow_anonymous true" >> "$CONF"
fi

exec /usr/sbin/mosquitto -c "$CONF"
