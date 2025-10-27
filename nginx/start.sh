#!/bin/sh
set -eu

# Defaults if not provided
: "${ACTIVE_POOL:=blue}"
: "${PORT:=3000}"

NGINX_CONF="/etc/nginx/nginx.conf"

cat > "$NGINX_CONF" <<EOF
worker_processes auto;
events { worker_connections 1024; }

http {
    include       mime.types;
    default_type  application/octet-stream;

    # Tight timeouts for quick failure detection
    proxy_connect_timeout 1s;
    proxy_send_timeout 5s;
    proxy_read_timeout 5s;

    # upstream primary, backup configured according to ACTIVE_POOL
    upstream primary_upstream {
EOF

if [ "$ACTIVE_POOL" = "blue" ]; then
  cat >> "$NGINX_CONF" <<EOF
        server app_blue:${PORT} max_fails=1 fail_timeout=2s;
        server app_green:${PORT} backup;
EOF
else
  cat >> "$NGINX_CONF" <<EOF
        server app_green:${PORT} max_fails=1 fail_timeout=2s;
        server app_blue:${PORT} backup;
EOF
fi

cat >> "$NGINX_CONF" <<'EOF'
    }

    server {
        listen 80;

        # Route all traffic through the upstream
        location / {
            proxy_pass http://primary_upstream;
            proxy_http_version 1.1;

            # Forward headers to the upstream and back to client
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;

            # Retry rules: on error/timeout/http_5xx re-try to next upstream
            proxy_next_upstream error timeout invalid_header http_500 http_502 http_503 http_504;
            proxy_next_upstream_tries 2;

            # Client side limits (keep requests < 10s)
            send_timeout 5s;
        }

        # Simple health endpoint for nginx container
        location = /healthz {
            access_log off;
            return 200 "ok\n";
        }
    }
}
EOF

# start nginx in foreground
nginx -g "daemon off;"
