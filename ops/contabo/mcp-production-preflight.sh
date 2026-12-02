#!/usr/bin/env bash
set -euo pipefail
umask 077

live=/var/www/universal-web
release=/opt/universal-web/releases/0.5.1
theme=carlosbarcelo
theme_dir="$live/themes/$theme"

for file in app/core.php app/bootstrap.php; do
  cmp -s -- "$live/$file" "$release/$file"
done
test -f "$theme_dir/layout.php" && test -f "$theme_dir/theme.json"
if [ -n "$(find "$theme_dir" ! -type d ! -type f -print -quit)" ]; then
  echo 'theme_archive=FAIL reason=unsupported_member'
  exit 1
fi

save=$(mktemp -d "$HOME/uw-mcp-preflight.XXXXXXXX")
tar -C "$live/themes" -czf "$save/theme.tar.gz" "$theme"
tar -C "$live/themes" --compare -zf "$save/theme.tar.gz"
(
  cd "$save"
  sha256sum theme.tar.gz > SHA256SUMS
  sha256sum -c SHA256SUMS
)
printf 'theme_archive=OK directory=%s\n' "$save"

printf 'nginx=%s php_fpm=%s\n' \
  "$(systemctl is-active nginx.service || true)" \
  "$(systemctl is-active php8.3-fpm.service || true)"
php -r '
$ok = extension_loaded("curl") && extension_loaded("pdo_sqlite") && extension_loaded("mbstring");
printf("php_cli=%s required_extensions=%s\n", PHP_VERSION, $ok ? "OK" : "FAIL");
exit($ok ? 0 : 1);
'
