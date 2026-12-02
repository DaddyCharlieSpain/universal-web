#!/usr/bin/env bash
set -euo pipefail
umask 077

[[ "$(id -u)" == 0 && $# == 1 ]]
archive=$1
commit=78b6997b567876b8578d4627b3521b2c157469f4
host=cms.carlosbarcelo.es
base=/opt/universal-web-mcp-draft-pilot
release="$base/releases/$commit"
state=/etc/universal-web-mcp-draft-pilot
locations=/etc/nginx/uw-mcp-prod-draft.locations.conf
fastcgi=/etc/nginx/snippets/uw-mcp-prod-draft-fastcgi.inc
site=$(readlink -f /etc/nginx/sites-enabled/universal-web)
active=/var/www/universal-web

exec 9>/run/lock/uw-mcp-prod-draft-install.lock
flock -n 9
[[ "$site" == /etc/nginx/sites-available/* && -f "$site" ]]
[[ -S /run/php/php8.3-fpm.sock && -f /etc/universal-web-mcp-prod/enabled ]]
for path in "$base" "$state" "$locations" "$fastcgi"; do
    [[ ! -e "$path" && ! -L "$path" ]] || { printf 'Ruta ya existente: %s\n' "$path" >&2; exit 1; }
done
[[ "$(git get-tar-commit-id < "$archive")" == "$commit" ]]
fingerprint=$(
    cd -- "$active"
    find app -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum | sha256sum | cut -d ' ' -f 1
)
[[ "$fingerprint" == feb619ee962bfaa2901b704f98ef58992b03a1ae344bfd86ebdfcf1cb18957ae ]] ||
    { echo 'La huella activa cambió. Se requiere una nueva validación de la candidata.' >&2; exit 1; }

origin() {
    curl -sS --max-time 10 --noproxy '*' --resolve "$host:443:127.0.0.1" "$@"
}
code() {
    origin -o /dev/null -w '%{http_code}' "$@"
}
public_code() {
    curl -sS --max-time 10 --noproxy '*' -o /dev/null -w '%{http_code}' "$@"
}
reader_before=$(origin -f "https://$host/.well-known/oauth-protected-resource/mcp/chatgpt")
[[ "$(code --data '{}' "https://$host/mcp/chatgpt")" == 401 ]]
admin_before=$(public_code "https://$host/admin/")
[[ "$admin_before" == 302 || "$admin_before" == 303 || "$admin_before" == 403 ]]
nginx -t

backup=$(mktemp -d /root/uw-mcp-draft-closed.XXXXXXXX)
cp -a -- "$site" "$backup/nginx-site.before"
printf '%s\n' "$site" > "$backup/site-path"
installed=0
changed_site=0
temp=

replace_site() {
    temp=$(mktemp "${site}.draft-pilot.XXXXXXXX") || return
    cp --preserve=mode,ownership -- "$1" "$temp" || return
    mv -fT -- "$temp" "$site" || return
    temp=
}

cleanup() {
    local result=$?
    if [[ -n "$temp" ]]; then rm -f -- "$temp"; fi
    if [[ "$installed" == 1 ]]; then return "$result"; fi
    set +e
    if [[ "$changed_site" == 1 ]]; then
        if ! cmp -s -- "$site" "$backup/nginx-site.after"; then
            printf 'closed_install_rollback=MANUAL backup=%s\n' "$backup" >&2
            return "$result"
        fi
        if ! (set -e; replace_site "$backup/nginx-site.before"); then
            printf 'closed_install_rollback=FAIL backup=%s\n' "$backup" >&2
            return "$result"
        fi
        if ! nginx -t || ! systemctl reload nginx.service; then
            printf 'closed_install_rollback=FAIL backup=%s\n' "$backup" >&2
            return "$result"
        fi
    fi
    rm -f -- "$locations" "$fastcgi"
    rm -rf -- "$state" "$base"
    printf 'closed_install_rollback=OK backup=%s\n' "$backup"
    return "$result"
}
trap cleanup EXIT

mkdir -m 0755 "$base" "$base/releases"
mkdir -m 0700 "$base/.prepare"
python3 - "$archive" "$base/.prepare" <<'PY'
from pathlib import PurePosixPath
import sys, tarfile
with tarfile.open(sys.argv[1], "r:") as package:
    entries = package.getmembers()
    for member in entries:
        path = PurePosixPath(member.name)
        if path.is_absolute() or ".." in path.parts or not (member.isdir() or member.isfile()):
            raise SystemExit("Tipo o ruta inesperada en el paquete.")
    package.extractall(sys.argv[2], filter="data")
PY
find "$base/.prepare" -type d -exec chmod 0755 {} +
find "$base/.prepare" -type f -exec chmod 0644 {} +
chown -R root:root "$base/.prepare"
mv -T -- "$base/.prepare" "$release"

src="$release/ops/contabo"
php -l "$src/mcp-prod-draft-endpoint.php"
php -l "$src/mcp-prod-draft.config.example.php"
install -d -m 0750 -o root -g www-data "$state"
install -m 0640 -o root -g www-data "$src/mcp-prod-draft.config.example.php" "$state/config.php"
runuser -u www-data -- test -r "$state/config.php"
runuser -u www-data -- test -r "$src/mcp-prod-draft-endpoint.php"
[[ ! -e "$state/enabled" && ! -L "$state/enabled" ]]

python3 - "$site" "$backup/nginx-site.after" "$locations" <<'PY'
from pathlib import Path
import re, sys
source, dest = map(Path, sys.argv[1:3])
value = source.read_text()
anchor = r"(?m)^(\s*)include /etc/nginx/uw-mcp-prod-mcp\.locations\.conf;[ \t]*$"
new, count = re.subn(anchor, lambda m: m[0] + "\n" + m[1] + f"include {sys.argv[3]};", value)
if count != 1 or sys.argv[3] in value or not re.search(r"(?m)^\s*server_name\s+cms\.carlosbarcelo\.es\s*;", value):
    raise SystemExit("No se encontró el include único del CMS esperado.")
dest.write_text(new)
PY
chmod --reference="$backup/nginx-site.before" "$backup/nginx-site.after"
chown --reference="$backup/nginx-site.before" "$backup/nginx-site.after"
sed "s/__PILOT_COMMIT__/$commit/g" "$src/uw-mcp-prod-draft-fastcgi.inc.example" > "$backup/fastcgi.inc"
printf '\naccess_log off;\nfastcgi_cache off;\nfastcgi_intercept_errors off;\n' >> "$backup/fastcgi.inc"
install -m 0644 "$backup/fastcgi.inc" "$fastcgi"
install -m 0644 "$src/mcp-prod-draft.locations.conf.example" "$locations"
cmp -s -- "$site" "$backup/nginx-site.before"
replace_site "$backup/nginx-site.after"
changed_site=1
nginx -t
systemctl reload nginx.service

endpoint="https://$host/mcp/draft-pilot"
meta="https://$host/.well-known/oauth-protected-resource/mcp/draft-pilot"
for _ in $(seq 1 8); do
    post=$(origin -D "$backup/pilot-post.headers" -o /dev/null -w '%{http_code}' --data '{}' "$endpoint")
    get=$(origin -D "$backup/pilot-meta.headers" -o /dev/null -w '%{http_code}' "$meta")
    if [[ "$post" == 404 && "$get" == 404 ]] &&
        grep -iq '^Cache-Control: no-store' "$backup/pilot-post.headers" &&
        grep -iq '^Cache-Control: no-store' "$backup/pilot-meta.headers"; then
        break
    fi
    sleep 1
done
[[ "$post" == 404 && "$get" == 404 ]]
grep -iq '^Cache-Control: no-store' "$backup/pilot-post.headers"
grep -iq '^Cache-Control: no-store' "$backup/pilot-meta.headers"
reader_after=$(origin -f "https://$host/.well-known/oauth-protected-resource/mcp/chatgpt")
[[ "$reader_before" == "$reader_after" && "$(code --data '{}' "https://$host/mcp/chatgpt")" == 401 ]]
admin_after=$(public_code "https://$host/admin/")
edge_post=$(public_code --data '{}' "$endpoint")
edge_get=$(public_code "$meta")
[[ "$admin_before" == "$admin_after" ]]
for status in "$edge_post" "$edge_get"; do
    [[ "$status" == 404 || "$status" == 302 || "$status" == 303 || "$status" == 403 ]]
done
[[ ! -e "$state/enabled" && ! -L "$state/enabled" ]]
installed=1
printf 'prod_draft_public mcp_http=%s metadata_http=%s admin_before=%s admin_after=%s\n' "$edge_post" "$edge_get" "$admin_before" "$admin_after"
printf 'prod_draft_closed=OK commit=%s mcp_http=%s metadata_http=%s reader=UNCHANGED backup=%s\n' "$commit" "$post" "$get" "$backup"
