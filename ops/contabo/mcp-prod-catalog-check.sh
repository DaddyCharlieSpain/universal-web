#!/usr/bin/env bash
set -euo pipefail
umask 077

root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
live=/var/www/universal-web
for path in "$live" /opt/universal-web; do
  case "$root/" in "$path/"*) echo 'La candidata debe estar fuera de los árboles activos.'; exit 1 ;; esac
done
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/data"

python3 - "$live/data/universal.sqlite" "$work/data/universal.sqlite" <<'PY'
from contextlib import closing
from pathlib import Path
import sqlite3
import sys
source, dest = map(Path, sys.argv[1:])
with closing(sqlite3.connect(source.resolve(strict=True).as_uri() + "?mode=ro", uri=True)) as live:
    with closing(sqlite3.connect(dest)) as copy:
        live.backup(copy)
        assert copy.execute("PRAGMA journal_mode=DELETE").fetchone() == ("delete",)
        assert copy.execute("PRAGMA integrity_check").fetchall() == [("ok",)]
        assert not copy.execute("PRAGMA foreign_key_check").fetchall()
        assert copy.execute("SELECT value FROM meta WHERE key='schema_version'").fetchone() == ("15",)
print("prod_sqlite_snapshot=OK schema=15")
PY

cat > "$work/check.php" <<'PHP'
<?php
declare(strict_types=1);

require $argv[1] . '/app/bootstrap.php';
$site = row("SELECT s.id, s.slug FROM sites s JOIN site_domains d ON d.site_id = s.id
             WHERE d.domain = ? LIMIT 1", ['cms.carlosbarcelo.es']);
if (!$site) {
    $site = row("SELECT s.id, s.slug FROM sites s JOIN site_domains d ON d.site_id = s.id
                 WHERE d.domain = ? LIMIT 1", ['carlosbarcelo.es']);
}
if (!$site) {
    $sites = rows("SELECT id, slug FROM sites WHERE theme = 'carlosbarcelo'");
    if (count($sites) !== 1) exit(2);
    $site = $sites[0];
}
McpContext::$token = ['site_id' => (int) $site['id'], 'owner_role' => 'editor', 'scopes' => ['read']];
$baseline = rows("SELECT * FROM site_publish ORDER BY site_id");
$dispatch = static fn(string $method, array $params = []): ?array =>
    mcp_chatgpt_dispatch(['jsonrpc' => '2.0', 'id' => 1, 'method' => $method, 'params' => $params],
        publishedCatalog: true);
$list = $dispatch('tools/list');
if (array_column($list['result']->tools ?? [], 'name') !== ['page_list', 'page_get', 'post_list', 'post_get']) exit(3);
foreach (['page_list' => 'pages', 'post_list' => 'posts'] as $tool => $field) {
    $r = $dispatch('tools/call', ['name' => $tool]);
    $items = $r['result']['structuredContent'][$field] ?? null;
    if (!is_array($items) || !$items) exit(4);
    foreach ($items as $item) {
        if (array_diff(array_keys($item), ['slug', 'title', 'lang', 'public_path', 'published_at'])) exit(5);
    }
}
foreach (['draft_create', 'draft_update', 'draft_image_upload', 'post_delete', 'publish_now', 'media_list', 'messages_list', 'site_get'] as $tool) {
    if (!isset($dispatch('tools/call', ['name' => $tool])['error'])) exit(6);
}
if ($baseline !== rows("SELECT * FROM site_publish ORDER BY site_id")) exit(7);
if (!preg_match('/^[a-z0-9-]+$/D', $site['slug'])) exit(8);
printf("prod_catalog=OK site_slug=%s tools=4 publisher_rows=UNCHANGED\n", $site['slug']);
PHP

if ! UW_DATA="$work/data" php -d display_errors=0 -d log_errors=0 "$work/check.php" "$root"; then
  echo 'prod_catalog=FAIL candidata o SQLite incompatibles; no se ha aplicado ningún cambio.'
  exit 1
fi
