#!/usr/bin/env bash
set -euo pipefail
umask 077
php_bin=${1:-php}
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(mktemp -d /tmp/uw-mcp-prod-draft-check.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
export UW_DATA="$work/data"
mkdir -- "$UW_DATA"
"$php_bin" -r '
    require $argv[1] . "/app/bootstrap.php";
    $site = uw_install([
        "site_name" => "Carlos Barcelo Serrabona", "domain" => "localhost",
        "admin_name" => "Synthetic", "admin_email" => "synthetic@example.invalid",
        "admin_password" => bin2hex(random_bytes(20)), "timezone" => "UTC",
    ])["site"];
    $svc = new SiteService($site);
    $post = $svc->savePost(["title" => "Fixture original"], draftOnly: true);
    q("UPDATE posts SET status = ?, published_at = ? WHERE id = ?", ["published", now(), $post["id"]]);
    q("INSERT INTO site_publish (site_id, config, dirty) VALUES (?, ?, 0)
        ON CONFLICT(site_id) DO UPDATE SET config=excluded.config, dirty=0",
        [$site["id"], json_enc(["mode" => "static", "auto_publish" => true, "target" => "download"])]);
' "$root"
"$php_bin" -l "$root/ops/contabo/mcp-prod-draft-endpoint.php"
"$php_bin" -l "$root/ops/contabo/mcp-prod-draft.config.example.php"
UW_PILOT_PRODUCTION_COPY=1 "$php_bin" "$root/tests/mcp-draft-pilot.php"
