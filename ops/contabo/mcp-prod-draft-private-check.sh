#!/usr/bin/env bash
set -euo pipefail
umask 077

root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
live=/var/www/universal-web
release=/opt/universal-web/releases/0.5.1
case "$root/" in "$live/"*|/opt/universal-web/*|/opt/universal-web-mcp-draft-pilot/*)
    printf 'Se requiere una copia de trabajo aislada.\n' >&2
    exit 1
esac
[[ "$(id -u)" != 0 ]]

python3 - <<'PY'
import socket
if {name for _, name in socket.if_nameindex()} != {"lo"}:
    raise SystemExit("Ejecutar en un espacio de red aislado con unshare --net.")
PY

active=$(readlink -f -- "$live")
manifest() (
    cd -- "$1"
    find app -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum
)
work=$(mktemp -d /tmp/uw-mcp-prod-draft-check.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir -- "$work/data"
manifest "$active" > "$work/active-app"
[[ -s "$work/active-app" ]]
printf 'active_path=%s\n' "$active"
grep -E '^const UW_(VERSION|SCHEMA)[[:space:]]*=' "$active/app/core.php"
printf 'active_app_manifest_sha256=%s\n' "$(sha256sum "$work/active-app" | cut -d ' ' -f 1)"
if [[ -e "$active/.git" ]]; then
    printf 'active_git_head=%s\n' "$(git -C "$active" rev-parse --verify HEAD)"
    if git -C "$active" diff --quiet HEAD -- app; then
        printf 'active_git_tracked_app_clean=YES\n'
    else
        printf 'active_git_tracked_app_clean=NO\n'
    fi
else
    printf 'active_git_head=UNAVAILABLE\n'
fi
if [[ -d "$release/app" ]]; then
    manifest "$release" > "$work/release-app"
    if cmp -s -- "$work/active-app" "$work/release-app"; then
        printf 'active_app_matches_051_release=YES\n'
    else
        printf 'active_app_matches_051_release=NO\n'
    fi
fi
printf 'candidate_commit=%s\n' "$(git -C "$root" rev-parse --verify HEAD)"

python3 - "$live/data/universal.sqlite" "$work/data/universal.sqlite" <<'PY'
from contextlib import closing
from pathlib import Path
import sqlite3
import sys

source, target = map(Path, sys.argv[1:])
if source.resolve(strict=True) != source or target.exists():
    raise SystemExit("Rutas SQLite inesperadas.")
with closing(sqlite3.connect(source.as_uri() + "?mode=ro", uri=True, timeout=5)) as live:
    with closing(sqlite3.connect(target)) as copy:
        live.backup(copy)
        if copy.execute("PRAGMA journal_mode=DELETE").fetchone() != ("delete",):
            raise SystemExit("No se pudo aislar el journal.")
        if copy.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
            raise SystemExit("Integridad de la copia inválida.")
        if copy.execute("PRAGMA foreign_key_check").fetchall():
            raise SystemExit("Referencias inválidas en la copia.")
        if copy.execute("SELECT value FROM meta WHERE key='schema_version'").fetchone() != ("15",):
            raise SystemExit("Esquema esperado 15.")
        if copy.execute("SELECT COUNT(*) FROM sites WHERE slug='carlos-barcelo-serrabona'").fetchone() != (1,):
            raise SystemExit("No se encontró el sitio productivo acordado.")
        if copy.execute("SELECT 1 FROM sqlite_master WHERE name LIKE 'mcp_pilot_%'").fetchone():
            raise SystemExit("La copia ya contiene objetos del piloto.")
print("production_copy=OK sqlite=OK foreign_keys=OK schema=15")
PY

for file in app/bootstrap.php app/mcp-draft-pilot.php ops/contabo/mcp-prod-draft-endpoint.php ops/contabo/mcp-prod-draft.config.example.php tests/mcp-draft-pilot.php; do
    php -l "$root/$file"
done
if ! UW_DATA="$work/data" UW_PILOT_PRODUCTION_COPY=1 php -d display_errors=0 "$root/tests/mcp-draft-pilot.php" >"$work/check.log" 2>&1; then
    # Tracebacks and the copied database stay private.
    printf 'prod_draft_private_check=FAIL\n' >&2
    exit 1
fi
grep -E '^(Production snapshot original posts and publisher unchanged|MCP isolated pilot OK:)' "$work/check.log"
printf 'prod_draft_private_check=OK migration=COPY_ONLY controls=OK recovery=OK\n'
