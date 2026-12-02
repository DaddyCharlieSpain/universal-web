#!/usr/bin/env bash
set -euo pipefail
umask 077

src=$(cd -- "$(dirname -- "$0")" && pwd)
host=cms.carlosbarcelo.es
port=18443
if [ -n "$(ss -Hlnt '( sport = :18443 )')" ]; then
  echo 'El puerto de ensayo 18443 está ocupado.'
  exit 1
fi

work=$(mktemp -d)
pid=
cleanup() {
  if [ -n "$pid" ]; then
    kill -QUIT "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
cp "$src/mcp-prod-oidc.locations.conf.example" "$work/locations.conf"
cp "$src/uw-mcp-prod-oidc-proxy.inc" "$work/"

openssl req -x509 -newkey rsa:2048 -nodes -days 1   -subj "/CN=$host" -addext "subjectAltName=DNS:$host"   -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
cat > "$work/nginx.conf" <<'NGINX'
worker_processes 1;
pid nginx.pid;
error_log error.log warn;
events { worker_connections 64; }
http {
    access_log off;
    client_body_temp_path client-body;
    proxy_temp_path proxy;
    fastcgi_temp_path fastcgi;
    uwsgi_temp_path uwsgi;
    scgi_temp_path scgi;
    server {
        listen 127.0.0.1:18443 ssl;
        server_name cms.carlosbarcelo.es;
        ssl_certificate cert.pem;
        ssl_certificate_key key.pem;
        include locations.conf;
        location / { return 404; }
    }
}
NGINX

nginx -t -p "$work/" -c "$work/nginx.conf"
nginx -p "$work/" -c "$work/nginx.conf" -g 'daemon off;' &
pid=$!

request() {
  curl -sS --max-time 5 --noproxy '*' --cacert "$work/cert.pem"     --resolve "$host:$port:127.0.0.1" "$@"
}
for _ in $(seq 1 10); do
  if request -o /dev/null "https://$host:$port/" 2>/dev/null; then break; fi
  kill -0 "$pid"
  sleep 1
done

check_metadata() {
  request -f "https://$host:$port$1" |
    python3 -c '
import json, sys
d = json.load(sys.stdin)
expected = "https://cms.carlosbarcelo.es/oidc-prod/realms/uw-mcp-prod"
if d.get("issuer") != expected or "S256" not in d.get("code_challenge_methods_supported", []):
    sys.exit("issuer_or_pkce=FAIL")
print("metadata=OK issuer_and_pkce=S256")
'
}
check_metadata '/.well-known/oauth-authorization-server/oidc-prod/realms/uw-mcp-prod'
check_metadata '/oidc-prod/realms/uw-mcp-prod/.well-known/openid-configuration'

for path in /admin/ /oidc-prod/admin/   /oidc-prod/realms/master/.well-known/openid-configuration   /mcp /mcp/chatgpt /data/universal.sqlite; do
  code=$(request -o /dev/null -w '%{http_code}' "https://$host:$port$path")
  if [ "$code" != 404 ]; then
    printf 'unexpected_path=%s http=%s\n' "$path" "$code"
    exit 1
  fi
done
echo 'oidc_prod_https_private=OK blocked_paths=404'
