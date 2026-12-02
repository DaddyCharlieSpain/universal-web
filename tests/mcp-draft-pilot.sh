#!/usr/bin/env bash
set -euo pipefail
umask 077
php_bin=${1:-php}
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d "${TMPDIR:-/tmp}/uw-mcp-pilot.XXXXXXXX")
server=
cleanup() {
    local status=$?
    if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi
    if [[ "$status" != 0 && -f "$fixture/http.log" ]]; then tail -n 25 "$fixture/http.log" >&2; fi
    rm -rf -- "$fixture"
}
trap cleanup EXIT
export UW_MCP_PILOT_HOME="$fixture" UW_DATA="$fixture/data"
mkdir -- "$UW_DATA"
for file in "$root"/ops/contabo/mcp-draft-pilot*.php "$root/app/mcp-draft-pilot.php" "$root/tests/mcp-draft-pilot.php"; do
    "$php_bin" -l "$file"
done
"$php_bin" "$root/tests/mcp-draft-pilot.php"

cat > "$fixture/config.php" <<'PHP'
<?php
return ['enabled' => true, 'token_id' => 1, 'subject' => 'synthetic-only', 'introspection_secret' => 'synthetic-only']
    + require getenv('UW_PILOT_CONFIG_EXAMPLE');
PHP
export UW_PILOT_CONFIG_EXAMPLE="$root/ops/contabo/mcp-draft-pilot.config.example.php"
port=${UW_PILOT_TEST_PORT:-18931}
"$php_bin" -S "127.0.0.1:$port" "$root/ops/contabo/mcp-draft-pilot-router.php" > "$fixture/http.log" 2>&1 &
server=$!
http() {
    local target="http://127.0.0.1:$port$1"
    shift
    curl --noproxy '*' -sS --max-time 2 -o "$fixture/http.body" -w '%{http_code}' -H 'Host: mcp-staging.carlosbarcelo.es' "$@" "$target"
}
metadata=/.well-known/oauth-protected-resource/mcp/draft-pilot
status=
for attempt in {1..30}; do
    if status=$(http "$metadata" 2>/dev/null); then break; fi
    kill -0 "$server"
    sleep .1
done
[[ "$status" == 404 ]]
touch "$fixture/enabled"
[[ "$(http "$metadata")" == 200 ]]
"$php_bin" -r '
    $metadata = json_decode(file_get_contents($argv[1]), true, flags: JSON_THROW_ON_ERROR);
    if ($metadata["scopes_supported"] !== ["uw:read", "uw:drafts:write"]
        || $metadata["resource"] !== "https://mcp-staging.carlosbarcelo.es/mcp/draft-pilot") exit(1);
' "$fixture/http.body"
[[ "$(http /mcp/draft-pilot -X POST)" == 401 ]]
[[ "$(http /mcp/chatgpt -X POST)" == 404 ]]
rm -- "$fixture/enabled"
[[ "$(http "$metadata")" == 404 ]]
[[ "$(http /mcp/draft-pilot -X POST)" == 404 ]]
echo 'MCP isolated pilot HTTP OK: isolated discovery, OAuth challenge and independent shutdown'
