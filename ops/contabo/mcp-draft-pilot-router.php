<?php
declare(strict_types=1);

// Standalone loopback router for a detached staging fixture. Never include it in the CMS front controller.
$path = parse_url($_SERVER['REQUEST_URI'] ?? '', PHP_URL_PATH);
$home = getenv('UW_MCP_PILOT_HOME');
$data = getenv('UW_DATA');
if (PHP_SAPI !== 'cli-server'
    || !in_array($_SERVER['REMOTE_ADDR'] ?? '', ['127.0.0.1', '::1'], true)
    || !in_array($path, ['/mcp/draft-pilot', '/.well-known/oauth-protected-resource/mcp/draft-pilot'], true)
    || !$home || realpath($home) !== $home || !str_starts_with(basename($home), 'uw-mcp-pilot.')
    || $data !== $home . '/data' || realpath($data) !== $data
    || !is_file($data . '/universal.sqlite') || is_link($data . '/universal.sqlite')
    || !is_file($home . '/enabled') || !is_readable($home . '/config.php')) {
    http_response_code(404);
    exit;
}

require dirname(__DIR__, 2) . '/app/bootstrap.php';
require dirname(__DIR__, 2) . '/app/mcp-draft-pilot.php';
$config = require $home . '/config.php';
$cfg = is_array($config) ? mcp_pilot_config($config) : null;
if (!$cfg || UW_VERSION !== '0.5.1' || UW_SCHEMA !== 15
    || !val("SELECT 1 FROM sqlite_master WHERE type = 'trigger' AND name = 'mcp_pilot_post_revision'")) {
    http_response_code(404);
    exit;
}
mcp_pilot_handle($path, $_SERVER['REQUEST_METHOD'] ?? '', $cfg);
