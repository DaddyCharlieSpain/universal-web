#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077

[ "$(id -u)" = 0 ] || { echo 'Este instalador requiere sudo.'; exit 1; }
src=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
live=/var/www/universal-web
release=/opt/universal-web/releases/0.5.1
target=/opt/universal-web-mcp-prod
settings=/etc/universal-web-mcp-prod
realm=uw-mcp-prod
resource=https://cms.carlosbarcelo.es/mcp/chatgpt
token_id=2

for path in "$target" "$settings"; do
  [ ! -e "$path" ] && [ ! -L "$path" ] || { echo 'Ya existe una instalación MCP privada.'; exit 1; }
done
for file in app/core.php app/bootstrap.php; do cmp -s -- "$live/$file" "$release/$file"; done

runuser -u www-data -- python3 - "$live/data/universal.sqlite" "$token_id" <<'PY'
from contextlib import closing
from pathlib import Path
import sqlite3
import sys
db, token = sys.argv[1:]
with closing(sqlite3.connect(Path(db).as_uri() + "?mode=ro", uri=True)) as conn:
    row = conn.execute("""SELECT t.scopes, u.password_hash, u.is_superadmin, su.role, s.slug
        FROM tokens t JOIN sites s ON s.id=t.site_id JOIN users u ON u.id=t.created_by
        JOIN site_users su ON su.user_id=u.id AND su.site_id=s.id
        WHERE t.id=? AND t.revoked_at IS NULL""", (token,)).fetchone()
    if row != ("read", "!", 0, "editor", "carlos-barcelo-serrabona"):
        raise SystemExit("prod_binding=FAIL")
print("prod_binding_fpm=OK")
PY

session=$(runuser -u uw-keycloak-prod -- mktemp -d)
work=$(mktemp -d)
trap 'rm -rf -- "$session" "$work"' EXIT
kcadm() {
  runuser -u uw-keycloak-prod -- /opt/uw-keycloak-prod/bin/kcadm.sh "$@" --config "$session/admin"
}

kcadm config credentials --server http://127.0.0.1:8280/oidc-prod   --realm master --user uw-prod-bootstrap </dev/tty

introspector=$(kcadm get clients -r "$realm" -q "clientId=$resource" --fields id,clientId,enabled |
  python3 -c '
import json,sys
items = [x for x in json.load(sys.stdin) if x["clientId"] == sys.argv[1]]
if len(items) != 1 or items[0]["enabled"] is not False:
    sys.exit("Cliente de introspección inesperado.")
print(items[0]["id"])
' "$resource")

subject=$(kcadm get users -r "$realm" -q username=uw-mcp-prod-reader -q exact=true --fields id,username,enabled |
  python3 -c '
import json,sys
users = json.load(sys.stdin)
if len(users) != 1 or users[0]["username"] != "uw-mcp-prod-reader" or users[0]["enabled"] is not False:
    sys.exit("Usuario productivo inesperado.")
print(users[0]["id"])
')

kcadm get "clients/$introspector/client-secret" -r "$realm" |
php -r '
$secret = json_decode(stream_get_contents(STDIN), true)["value"] ?? "";
if (!is_string($secret) || $secret === "") exit(1);
$issuer = "https://cms.carlosbarcelo.es/oidc-prod/realms/uw-mcp-prod";
$config = [
    "host" => "cms.carlosbarcelo.es", "issuer" => $issuer,
    "introspection_url" => $issuer . "/protocol/openid-connect/token/introspect",
    "introspection_id" => $argv[1], "introspection_secret" => $secret,
    "client_id" => "chatgpt-uw-prod", "subject" => $argv[2],
    "site_slug" => "carlos-barcelo-serrabona", "token_id" => (int) $argv[3],
    "published_catalog" => true, "drafts_enabled" => false, "draft_media_enabled" => false,
];
echo "<?php\nreturn " . var_export($config, true) . ";\n";
' "$resource" "$subject" "$token_id" > "$work/config.php"

php -l "$work/config.php"
for path in ops/contabo/mcp-prod-endpoint.php app/mcp-chatgpt.php app/mcp-chatgpt-media.php app/mcp-chatgpt-catalog.php; do
  php -l "$src/$path"
done

install -d -m 0750 -o root -g www-data "$target" "$settings"
install -m 0640 -o root -g www-data "$work/config.php" "$settings/config.php"
install -m 0640 -o root -g www-data "$src/ops/contabo/mcp-prod-endpoint.php" "$target/endpoint.php"
for module in mcp-chatgpt mcp-chatgpt-media mcp-chatgpt-catalog; do
  install -m 0640 -o root -g www-data "$src/app/$module.php" "$target/$module.php"
done

runuser -u www-data -- php -r '
register_shutdown_function(static function (): void {
    if (http_response_code() !== 404) exit(1);
    echo "prod_mcp_private=OK disabled_http=404\n";
});
$_SERVER["REQUEST_URI"] = "/mcp/chatgpt";
$_SERVER["REQUEST_METHOD"] = "POST";
require "/opt/universal-web-mcp-prod/endpoint.php";
'
