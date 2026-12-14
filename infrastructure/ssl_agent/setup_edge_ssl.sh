#!/usr/bin/env bash
# Idempotent setup script for SHAMIIT Edge Nginx (IPv4 + IPv6 dual-stack) and
# automated Let's Encrypt SSL provisioning daemon (`shamiit-ssl-agent.service`).
set -euo pipefail

SSL_SECRET="${1:-${MASTER_SYNC_SECRET:-}}"
if [ -z "$SSL_SECRET" ]; then
  echo "ERROR: Pass SSL secret as arg 1 or set MASTER_SYNC_SECRET in environment." >&2
  exit 1
fi
ACME_EMAIL="${ACME_EMAIL:-admin@shamiit.com}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PUBLIC_IPV4="$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | head -n1)"
PUBLIC_IPV6="$(ip -6 -o addr show scope global | grep -v 'temporary' | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)"

echo "Detected IPv4=${PUBLIC_IPV4:-none} IPv6=${PUBLIC_IPV6:-none}"

mkdir -p /etc/nginx/edushamiit_ssl/certs /var/www/edushamiit-acme/.well-known/acme-challenge
chmod 755 /var/www/edushamiit-acme /var/www/edushamiit-acme/.well-known /var/www/edushamiit-acme/.well-known/acme-challenge

# Clean up any leftover custom map size override (HestiaCP/nginx.conf already configures hash bucket sizes)
rm -f /etc/nginx/conf.d/00-edushamiit-map.conf

# Generate readable default fallback cert for unknown SNI connections (owned root:www-data 0640)
if [ ! -f /etc/nginx/edushamiit_ssl/default-fallback.crt ] || [ ! -f /etc/nginx/edushamiit_ssl/default-fallback.key ]; then
  openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
    -keyout /etc/nginx/edushamiit_ssl/default-fallback.key \
    -out /etc/nginx/edushamiit_ssl/default-fallback.crt \
    -subj "/CN=edge.shamiit.local" >/dev/null 2>&1
fi
chown root:www-data /etc/nginx/edushamiit_ssl /etc/nginx/edushamiit_ssl/default-fallback.crt /etc/nginx/edushamiit_ssl/default-fallback.key
chmod 750 /etc/nginx/edushamiit_ssl
chmod 644 /etc/nginx/edushamiit_ssl/default-fallback.crt
chmod 640 /etc/nginx/edushamiit_ssl/default-fallback.key
touch /etc/nginx/edushamiit_ssl/ssl_certs.map /etc/nginx/edushamiit_ssl/ssl_keys.map

# Write dual-stack catch-all edge Nginx vhost cleanly alongside HestiaCP/shamiit-master
LISTEN_80_V6=""
LISTEN_443_V6=""
if [ -n "$PUBLIC_IPV6" ]; then
  LISTEN_80_V6="    listen [${PUBLIC_IPV6}]:80 default_server;"
  LISTEN_443_V6="    listen [${PUBLIC_IPV6}]:443 default_server ssl;"
fi

cat >/etc/nginx/conf.d/187.127.158.6.conf <<EOF
# EduSHAMIIT Multi-Tenant Catch-All Edge Gateway (IPv4 + IPv6 dual-stack + Let's Encrypt dynamic SNI)
map \$ssl_server_name \$edushamiit_ssl_cert {
    default /etc/nginx/edushamiit_ssl/default-fallback.crt;
    include /etc/nginx/edushamiit_ssl/ssl_certs.map;
}
map \$ssl_server_name \$edushamiit_ssl_key {
    default /etc/nginx/edushamiit_ssl/default-fallback.key;
    include /etc/nginx/edushamiit_ssl/ssl_keys.map;
}

server {
    listen ${PUBLIC_IPV4}:80 default_server;
${LISTEN_80_V6}
    server_name _;
    client_max_body_size 50M;

    # Serve Certbot HTTP-01 challenges first, falling back to Caddy On-Demand TLS
    location ^~ /.well-known/acme-challenge/ {
        root /var/www/edushamiit-acme;
        default_type "text/plain";
        try_files \$uri @caddy_acme;
    }

    location @caddy_acme {
        proxy_pass http://127.0.0.1:8088;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto http;
    }

    location / {
        proxy_pass http://127.0.0.1:8082;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto http;
        proxy_read_timeout 300s;
    }
}

server {
    listen ${PUBLIC_IPV4}:443 default_server ssl;
${LISTEN_443_V6}
    server_name _;
    client_max_body_size 50M;

    ssl_certificate \$edushamiit_ssl_cert;
    ssl_certificate_key \$edushamiit_ssl_key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:EDUSHAMIIT_SSL:10m;
    ssl_session_timeout 1d;

    location / {
        proxy_pass http://127.0.0.1:8082;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host \$http_host;
        proxy_read_timeout 300s;
    }
}
EOF

# Install shamiit-ssl-agent daemon
install -m 0755 "${SCRIPT_DIR}/shamiit_ssl_agent.py" /usr/local/bin/shamiit_ssl_agent.py
cat >/etc/shamiit-ssl-agent.env <<EOF
SSL_AGENT_BIND=0.0.0.0
SSL_AGENT_PORT=8899
SSL_AGENT_SECRET=${SSL_SECRET}
ACME_EMAIL=${ACME_EMAIL}
ACME_WEBROOT=/var/www/edushamiit-acme
EDUSHAMIIT_SSL_DIR=/etc/nginx/edushamiit_ssl
EOF
chmod 600 /etc/shamiit-ssl-agent.env

cat >/usr/local/bin/shamiit-ssl-agent-fw.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
DEFAULT_IFACE="$(ip route show default | awk '{print $5}' | head -n1 || true)"
if command -v iptables >/dev/null 2>&1; then
  if [ -n "$DEFAULT_IFACE" ]; then
    iptables -C INPUT -i "$DEFAULT_IFACE" -p tcp --dport 8899 -j DROP 2>/dev/null || \
      iptables -I INPUT 1 -i "$DEFAULT_IFACE" -p tcp --dport 8899 -j DROP
  fi
  for BR_IFACE in "docker+" "br-+"; do
    iptables -C INPUT -i "$BR_IFACE" -p tcp --dport 8899 -j ACCEPT 2>/dev/null || \
      iptables -I INPUT 1 -i "$BR_IFACE" -p tcp --dport 8899 -j ACCEPT
  done
fi
EOF
chmod 755 /usr/local/bin/shamiit-ssl-agent-fw.sh

cat >/etc/systemd/system/shamiit-ssl-agent.service <<'EOF'
[Unit]
Description=SHAMIIT Edge Let's Encrypt SSL Provisioning Agent
After=network-online.target nginx.service docker.service
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/shamiit-ssl-agent.env
ExecStartPre=-/usr/local/bin/shamiit-ssl-agent-fw.sh
ExecStart=/usr/bin/python3 /usr/local/bin/shamiit_ssl_agent.py
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

# Install certbot deploy renewal hook so renewals automatically sync Nginx ssl_certs.map
mkdir -p /etc/letsencrypt/renewal-hooks/deploy
cat >/etc/letsencrypt/renewal-hooks/deploy/99-shamiit-edge-ssl.sh <<'EOF'
#!/usr/bin/env bash
set -a
[ -f /etc/shamiit-ssl-agent.env ] && . /etc/shamiit-ssl-agent.env
set +a
curl -sS -X POST -H "X-SSL-Agent-Secret: ${SSL_AGENT_SECRET:-}" http://127.0.0.1:8899/ssl/sync >/dev/null 2>&1 || true
EOF
chmod 755 /etc/letsencrypt/renewal-hooks/deploy/99-shamiit-edge-ssl.sh

/usr/local/bin/shamiit-ssl-agent-fw.sh

# Disable legacy Caddy-only cert sync timer so it never overwrites Let's Encrypt ssl_certs.map
systemctl disable --now edushamiit-cert-sync.timer edushamiit-cert-sync.service 2>/dev/null || true

nginx -t
systemctl daemon-reload
systemctl enable shamiit-ssl-agent.service
systemctl restart shamiit-ssl-agent.service
systemctl reload nginx
sleep 1

curl -fsS http://127.0.0.1:8899/health
echo ""
echo "SHAMIIT_EDGE_SSL_SETUP_OK"
