<?php
declare(strict_types=1);

$path = parse_url($_SERVER['REQUEST_URI'] ?? '', PHP_URL_PATH);
$allowed = ['/mcp/chatgpt', '/.well-known/oauth-protected-resource/mcp/chatgpt'];
$configFile = '/etc/universal-web-mcp-prod/config.php';
$enableFile = '/etc/universal-web-mcp-prod/enabled';
if (!in_array($path, $allowed, true) || !is_file($enableFile) || !is_readable($configFile)) {
    http_response_code(404);
    exit;
}

$config = require $configFile;
$issuer = 'https://cms.carlosbarcelo.es/oidc-prod/realms/uw-mcp-prod';
if (!is_array($config) || ($config['host'] ?? null) !== 'cms.carlosbarcelo.es'
    || ($config['issuer'] ?? null) !== $issuer
    || ($config['introspection_url'] ?? null) !== $issuer . '/protocol/openid-connect/token/introspect'
    || ($config['site_slug'] ?? null) !== 'carlos-barcelo-serrabona'
    || ($config['client_id'] ?? null) !== 'chatgpt-uw-prod') {
    http_response_code(404);
    exit;
}
$config['enabled'] = true;
$config['published_catalog'] = true;
$config['drafts_enabled'] = false;
$config['draft_media_enabled'] = false;

require '/var/www/universal-web/app/bootstrap.php';
if (UW_VERSION !== '0.5.1' || UW_SCHEMA !== 15
    || realpath(UW_DATA) !== '/var/www/universal-web/data'
    || function_exists('mcp_chatgpt_handle')) {
    http_response_code(503);
    exit;
}
require __DIR__ . '/mcp-chatgpt.php';
mcp_chatgpt_handle($path, $_SERVER['REQUEST_METHOD'] ?? '', $config);
