<?php
declare(strict_types=1);

header('Cache-Control: no-store');
$path = parse_url($_SERVER['REQUEST_URI'] ?? '', PHP_URL_PATH);
$state = '/etc/universal-web-mcp-draft-pilot';
if (PHP_SAPI !== 'fpm-fcgi'
    || !in_array($path, ['/mcp/draft-pilot', '/.well-known/oauth-protected-resource/mcp/draft-pilot'], true)
    || ($_SERVER['HTTP_HOST'] ?? null) !== 'cms.carlosbarcelo.es'
    || !is_file($state . '/enabled') || is_link($state . '/enabled')
    || !is_readable($state . '/config.php') || is_link($state . '/config.php')) {
    http_response_code(404);
    exit;
}

$config = require $state . '/config.php';
if (!is_array($config) || ($config['enabled'] ?? false) !== true) {
    http_response_code(404);
    exit;
}

$root = dirname(__DIR__, 2);
$data = '/var/www/universal-web/data';
$dbPath = $data . '/universal.sqlite';
try {
    if (realpath($data) !== $data || realpath($dbPath) !== $dbPath || !is_file($dbPath)) {
        throw new RuntimeException('Unexpected data path');
    }
    // Bootstrap must never auto-migrate the live database through this route.
    $probe = new PDO('sqlite:' . $dbPath, null, null, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::SQLITE_ATTR_OPEN_FLAGS => PDO::SQLITE_OPEN_READONLY,
    ]);
    $schema = (int) $probe->query("SELECT value FROM meta WHERE key = 'schema_version'")->fetchColumn();
    $ready = (int) $probe->query("SELECT COUNT(*) FROM sqlite_master WHERE
        (type = 'table' AND name = 'mcp_pilot_drafts') OR
        (type = 'trigger' AND name = 'mcp_pilot_post_revision')")->fetchColumn();
    if ($schema !== 15 || $ready !== 2) throw new RuntimeException('Pilot schema unavailable');
    $probe = null;
    putenv('UW_DATA=' . $data);
    define('UW_SKIP_SCHEMA_MIGRATION', true);
    require $root . '/app/bootstrap.php';
    require $root . '/app/mcp-draft-pilot.php';
    if (UW_VERSION !== '0.5.1' || UW_SCHEMA !== 15 || UW_DATA !== $data) {
        throw new RuntimeException('Candidate release mismatch');
    }
    $cfg = mcp_pilot_config($config, production: true);
    if ($cfg === null) {
        http_response_code(404);
        exit;
    }
    mcp_pilot_handle($path, $_SERVER['REQUEST_METHOD'] ?? '', $cfg);
} catch (Throwable $error) {
    error_log('[universal-web mcp production pilot] ' . $error::class);
    http_response_code(503);
}
