#!/usr/bin/env bash
set -euo pipefail
umask 077

[ "$(id -u)" = 0 ] || { echo 'Requiere sudo.'; exit 1; }
src=$(cd -- "$(dirname -- "$0")" && pwd -P)
host=cms.carlosbarcelo.es
site=$(readlink -f /etc/nginx/sites-enabled/universal-web)
marker=/etc/universal-web-mcp-prod/enabled
oidc=/etc/nginx/uw-mcp-prod-oidc.locations.conf
headers=/etc/nginx/uw-mcp-prod-oidc-proxy.inc
mcp=/etc/nginx/uw-mcp-prod-mcp.locations.conf
[[ "$site" == /etc/nginx/sites-available/* ]]
test -r "$site"
test -r /etc/universal-web-mcp-prod/config.php
test -r /opt/universal-web-mcp-prod/endpoint.php
test -S /run/php/php8.3-fpm.sock
for path in "$marker" "$oidc" "$headers" "$mcp"; do
  [ ! -e "$path" ] && [ ! -L "$path" ] ||
    { echo "Ya existe un archivo de activación: $path"; exit 1; }
done
nginx -t

backup=$(mktemp -d /root/uw-mcp-origin.XXXXXXXX)
cp -a -- "$site" "$backup/nginx-site.conf"
printf '%s\n' "$site" > "$backup/site-path"
temp=
done_ok=0

replace_site() {
  local source=$1
  temp=$(mktemp "${site}.uwmcp.XXXXXXXX")
  cp --preserve=mode,ownership -- "$source" "$temp"
  mv -fT -- "$temp" "$site"
  temp=
}

cleanup() {
  local status=$?
  if [ "$done_ok" = 0 ]; then
    set +e
    rm -f -- "$marker"
    replace_site "$backup/nginx-site.conf"
    if nginx -t && systemctl reload nginx.service; then
      rm -f -- "$oidc" "$headers" "$mcp"
      echo 'origin_rollback=OK'
    else
      echo "origin_rollback=FAIL backup=$backup" >&2
    fi
  fi
  if [ -n "$temp" ]; then rm -f -- "$temp"; fi
  return "$status"
}
trap cleanup EXIT

python3 - "$site" "$backup/nginx-site.next" <<'PY'
from pathlib import Path
import re
import sys
source, dest = map(Path, sys.argv[1:])
value = source.read_text()
if not re.search(r"(?m)^[ \t]*server_name[ \t]+cms\.carlosbarcelo\.es[ \t]*;", value):
    raise SystemExit("No se identificó el host CMS.")
anchor = r"(?m)^([ \t]*)root[ \t]+/var/www/universal-web/public[ \t]*;[ \t]*$"
def append(match):
    return (match[0] + "\n" + match[1] + "include /etc/nginx/uw-mcp-prod-oidc.locations.conf;"
            + "\n" + match[1] + "include /etc/nginx/uw-mcp-prod-mcp.locations.conf;")
next_value, changed = re.subn(anchor, append, value)
if changed != 1:
    raise SystemExit("No se identificó una única raíz CMS.")
dest.write_text(next_value)
PY
chmod --reference="$backup/nginx-site.conf" "$backup/nginx-site.next"
chown --reference="$backup/nginx-site.conf" "$backup/nginx-site.next"

install -m 0644 "$src/mcp-prod-oidc.locations.conf.example" "$oidc"
install -m 0644 "$src/uw-mcp-prod-oidc-proxy.inc" "$headers"
for path in /mcp/chatgpt /.well-known/oauth-protected-resource/mcp/chatgpt; do
  cat >> "$backup/mcp.locations" <<NGINX
location = $path {
    access_log off;
    client_max_body_size 64k;
    include fastcgi_params;
    fastcgi_cache off;
    fastcgi_intercept_errors off;
    fastcgi_param SCRIPT_FILENAME /opt/universal-web-mcp-prod/endpoint.php;
    fastcgi_param HTTP_AUTHORIZATION \$http_authorization;
    fastcgi_pass unix:/run/php/php8.3-fpm.sock;
}
NGINX
done
install -m 0644 "$backup/mcp.locations" "$mcp"
replace_site "$backup/nginx-site.next"
nginx -t
systemctl reload nginx.service

curl_origin() {
  curl -sS --max-time 10 --noproxy '*' --resolve "$host:443:127.0.0.1" "$@"
}
endpoint="https://$host/mcp/chatgpt"
metadata="https://$host/.well-known/oauth-protected-resource/mcp/chatgpt"
disabled_code=
for _ in $(seq 1 8); do
  disabled_code=$(curl_origin -o /dev/null -w '%{http_code}' "$metadata") || disabled_code=unavailable
  if [ "$disabled_code" = 404 ]; then break; fi
  sleep 1
done
printf 'prod_origin_disabled_http=%s\n' "$disabled_code"
test "$disabled_code" = 404

install -m 0640 -o root -g www-data /dev/null "$marker"
enabled_code=$(curl_origin -o "$backup/metadata.json" -w '%{http_code}' "$metadata")
printf 'prod_origin_enabled_metadata_http=%s\n' "$enabled_code"
test "$enabled_code" = 200
python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["resource"] == "https://cms.carlosbarcelo.es/mcp/chatgpt"
assert d["authorization_servers"] == ["https://cms.carlosbarcelo.es/oidc-prod/realms/uw-mcp-prod"]
assert d["scopes_supported"] == ["uw:read"]
print("prod_origin_metadata=OK scope=uw:read")
' < "$backup/metadata.json"
code=$(curl_origin -D "$backup/anonymous.headers" -o /dev/null -w '%{http_code}'   -H 'Content-Type: application/json' --data '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' "$endpoint")
printf 'prod_origin_anonymous_http=%s\n' "$code"
test "$code" = 401
grep -Eiq '^WWW-Authenticate: Bearer .*resource_metadata=' "$backup/anonymous.headers"
curl_origin -f "https://$host/.well-known/oauth-authorization-server/oidc-prod/realms/uw-mcp-prod" |
  python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["issuer"] == "https://cms.carlosbarcelo.es/oidc-prod/realms/uw-mcp-prod"
assert "S256" in d["code_challenge_methods_supported"]
'
done_ok=1
printf 'prod_origin=OK anonymous_http=401 rollback=%s\n' "$backup"
