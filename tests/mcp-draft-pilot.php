<?php
declare(strict_types=1);

$fixture = getenv('UW_DATA');
$worker = ($argv[1] ?? '') === 'worker';
$production = getenv('UW_PILOT_PRODUCTION_COPY') === '1';
$privateDirectory = $fixture && realpath($fixture) === $fixture && basename($fixture) === 'data'
    && preg_match('/^uw-mcp-prod-draft-check\.[a-zA-Z0-9]+$/D', basename(dirname($fixture)))
    && realpath($fixture . '/universal.sqlite') === $fixture . '/universal.sqlite';
if (PHP_SAPI !== 'cli' || !$fixture || !is_dir($fixture) || ($production && !$privateDirectory)
    || (!$production && !$worker && count(scandir($fixture)) !== 2)) {
    throw new RuntimeException('Set UW_DATA to a fresh empty fixture directory.');
}
if ($production) define('UW_SKIP_SCHEMA_MIGRATION', true);
require dirname(__DIR__) . '/app/bootstrap.php';
require dirname(__DIR__) . '/app/mcp-draft-pilot.php';

function expect(bool $ok, string $label): void
{
    if (!$ok) throw new RuntimeException($label);
}

function pilotCall(array $cfg, string $name, array $arguments): array
{
    return mcp_pilot_dispatch($cfg, ['jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
        'params' => compact('name', 'arguments')]);
}

function success(array $reply): array
{
    if (!isset($reply['result']['structuredContent']['post'])) {
        throw new RuntimeException('Expected synthetic draft result.');
    }
    return $reply['result']['structuredContent']['post'];
}

if ($worker) {
    [$cfg, $tool, $args] = json_decode(stream_get_contents(STDIN), true, flags: JSON_THROW_ON_ERROR);
    fwrite(STDOUT, "ready\n");
    echo json_enc(pilotCall($cfg, $tool, $args));
    exit;
}

function race(array $cfg, string $tool, array $first, array $second): array
{
    $workers = [];
    // Both clients enter the operation while a third connection holds the write lock.
    db()->exec('BEGIN IMMEDIATE');
    try {
        foreach ([$first, $second] as $args) {
            $proc = proc_open([PHP_BINARY, __FILE__, 'worker'], [['pipe', 'r'], ['pipe', 'w'], STDERR], $pipes);
            if (!is_resource($proc)) throw new RuntimeException('Unable to start concurrent writer.');
            [$input, $output] = $pipes;
            $workers[] = [$proc, $output];
            fwrite($input, json_enc([$cfg, $tool, $args]));
            fclose($input);
            stream_set_timeout($output, 5);
            expect(fgets($output) === "ready\n", 'Concurrent writer ready');
        }
    } finally {
        db()->exec('ROLLBACK');
    }
    $replies = [];
    foreach ($workers as [$proc, $output]) {
        $json = stream_get_contents($output);
        fclose($output);
        expect(proc_close($proc) === 0, 'Concurrent writer completed');
        $replies[] = json_decode($json, true, flags: JSON_THROW_ON_ERROR);
    }
    return $replies;
}

if ($production) {
    expect(UW_VERSION === '0.5.1' && UW_SCHEMA === 15
        && (int) val("SELECT value FROM meta WHERE key = 'schema_version'") === 15, 'Production schema mismatch');
    $site = site_by_id((int) val('SELECT id FROM sites WHERE slug = ?', [MCP_PILOT_PRODUCTION_SITE]));
    $originalPosts = rows('SELECT * FROM posts ORDER BY id');
    $maxOriginalId = (int) val('SELECT COALESCE(MAX(id), 0) FROM posts');
    $originalPublisher = rows('SELECT * FROM site_publish ORDER BY site_id');
} else {
    $site = uw_install([
        'site_name' => 'Universal Web MCP Lab', 'domain' => 'localhost',
        'admin_name' => 'Synthetic', 'admin_email' => 'test@example.invalid',
        'admin_password' => bin2hex(random_bytes(20)), 'timezone' => 'UTC',
    ])['site'];
}
expect(($site['slug'] ?? null) === ($production ? MCP_PILOT_PRODUCTION_SITE : MCP_PILOT_SITE), 'Pilot site guard');
$siteId = (int) $site['id'];
$svc = new SiteService($site);
db()->exec(file_get_contents(dirname(__DIR__) . '/ops/contabo/mcp-draft-pilot.sql'));
$unique = bin2hex(random_bytes(6));
$user = insert('users', ['email' => "pilot-$unique@example.invalid", 'name' => 'Pilot fixture',
    'password_hash' => '!', 'created_at' => now()]);
insert('site_users', ['site_id' => $siteId, 'user_id' => $user, 'role' => 'editor']);
$binding = ['site_id' => $siteId, 'scopes' => 'read', 'created_by' => $user, 'created_at' => now(), 'prefix' => 'oauth'];
$pilotId = insert('tokens', ['name' => $production ? MCP_PILOT_PRODUCTION_BINDING : MCP_PILOT_BINDING,
    'token_hash' => bin2hex(random_bytes(32))] + $binding);
$readId = insert('tokens', ['name' => 'Read-only fixture', 'token_hash' => bin2hex(random_bytes(32))] + $binding);
$exampleFile = $production ? 'mcp-prod-draft.config.example.php' : 'mcp-draft-pilot.config.example.php';
$example = require dirname(__DIR__) . '/ops/contabo/' . $exampleFile;
expect(mcp_pilot_config($example, $production) === null, 'Example disabled');
$config = ['enabled' => true, 'token_id' => $pilotId, 'introspection_secret' => 'synthetic-only', 'subject' => 'pilot-subject'] + $example;
$cfg = mcp_pilot_config($config, $production);
expect(is_array($cfg), 'Pilot configuration');
expect(mcp_pilot_config(['client_id' => 'chatgpt-uw-prod'] + $config, $production) === null, 'Read client configuration blocked');
expect(mcp_pilot_config($config, !$production) === null, 'Other environment configuration blocked');
$now = time();
$claims = ['iss' => $cfg['issuer'], 'sub' => $cfg['subject'], 'client_id' => $cfg['client_id'],
    'aud' => [$cfg['resource']], 'exp' => $now + 30, 'active' => true, 'scope' => implode(' ', mcp_pilot_scopes($cfg))];
expect(mcp_pilot_scopes($cfg) === ['uw:read', $production ? 'uw:drafts:pilot' : 'uw:drafts:write'], 'Environment-specific scope');
expect(mcp_pilot_authorized($cfg, $claims, $now), 'Pilot claims accepted');
foreach ([
    ['scope' => 'uw:read'], ['client_id' => 'chatgpt-uw-staging'], ['sub' => 'different'],
    ['iss' => 'https://other.invalid'], ['aud' => ['https://' . MCP_PILOT_HOST . MCP_CHATGPT_PATH]],
    ['active' => false], ['exp' => $now], ['nbf' => $now + 1],
] as $changed) {
    expect(!mcp_pilot_authorized($cfg, $changed + $claims, $now), 'Rejected claim: ' . array_key_first($changed));
}
expect(!mcp_pilot_authorized(['token_id' => $readId] + $cfg, $claims, $now), 'Read binding cannot authorize pilot');
if ($production) {
    expect(!mcp_pilot_authorized($cfg, ['scope' => 'uw:read uw:drafts:write'] + $claims, $now), 'Staging scope blocked');
}

$foreignDraft = $svc->savePost(['title' => 'Borrador ajeno ' . $unique], draftOnly: true);
$published = $svc->savePost(['title' => 'Publicado sintético ' . $unique], draftOnly: true);
$scheduled = $svc->savePost(['title' => 'Programado sintético ' . $unique], draftOnly: true);
q("UPDATE posts SET status = 'published', published_at = ? WHERE id = ?", [now(), $published['id']]);
q("UPDATE posts SET status = 'published', published_at = ? WHERE id = ?", ['2099-01-01 00:00:00', $scheduled['id']]);
if (!$production) q("INSERT INTO site_publish (site_id, config, dirty) VALUES (?, ?, 0)
    ON CONFLICT(site_id) DO UPDATE SET config = excluded.config, dirty = 0",
    [$siteId, json_enc(['mode' => 'static', 'auto_publish' => true, 'target' => 'download'])]);
$publisher = rows('SELECT * FROM site_publish ORDER BY site_id');
$outsideQuery = "SELECT * FROM posts WHERE id IN (?, ?, ?) ORDER BY id";
$outsideIds = [$foreignDraft['id'], $published['id'], $scheduled['id']];
$outside = rows($outsideQuery, $outsideIds);
$pages = rows('SELECT * FROM pages ORDER BY id');
$list = mcp_pilot_dispatch($cfg, ['jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/list']);
expect(array_column($list['result']['tools'], 'name') === ['draft_create', 'draft_get', 'draft_update'], 'Exact tool allowlist');

$request = ['title' => 'Piloto sintético ' . $unique, 'content' => '# Markdown', 'seo' => ['title' => 'SEO', 'noindex' => true],
    'request_key' => 'synthetic-key-0001'];
[$first, $second] = race($cfg, 'draft_create', $request, array_reverse($request, true));
$post = success($first);
expect($post === success($second) && $post['revision'] === 1 && $post['status'] === 'draft', 'Two creates yield one draft');
$id = $post['id'];
expect(val('SELECT COUNT(*) FROM mcp_pilot_drafts') === 1, 'One provenance row');
expect(val('SELECT published_at FROM posts WHERE id = ?', [$id]) === null, 'Draft has no publish date');
expect(isset(pilotCall($cfg, 'draft_create', ['title' => 'Cambio'] + $request)['error']), 'Same key with other data rejected');

$edit = ['id' => $id, 'revision' => 1, 'seo' => ['description' => 'Descripción']];
[$first, $second] = race($cfg, 'draft_update', ['title' => 'Editor A'] + $edit, ['title' => 'Editor B'] + $edit);
$successes = array_filter([$first, $second], static fn(array $reply): bool => isset($reply['result']));
$errors = array_filter([$first, $second], static fn(array $reply): bool => isset($reply['error']));
expect(count($successes) === 1 && count($errors) === 1
    && str_contains(reset($errors)['error']['message'], 'Conflicto de revisión'), 'One concurrent update and one conflict');
$post = success(pilotCall($cfg, 'draft_get', ['id' => $id]));
expect($post['revision'] === 2 && $post['content'] === '# Markdown'
    && in_array($post['title'], ['Editor A', 'Editor B'], true)
    && $post['seo']->title === 'SEO' && $post['seo']->description === 'Descripción', 'Markdown and partial SEO retained');
expect(success(pilotCall($cfg, 'draft_create', $request))['revision'] === 2, 'Retry after edit returns current revision');

foreach (['page_update', 'post_delete', 'publish_now', 'draft_cover_set'] as $name) {
    expect(isset(pilotCall($cfg, $name, ['id' => $id])['error']), 'Unavailable tool: ' . $name);
}
foreach (['status' => 'published', 'published_at' => '2099-01-01', 'slug' => 'other', 'excerpt' => 'other', 'seo' => ['image' => 'other']] as $field => $value) {
    expect(isset(pilotCall($cfg, 'draft_update', ['id' => $id, 'revision' => 2, $field => $value])['error']), 'Rejected field: ' . $field);
}
foreach ($outsideIds as $other) {
    expect(isset(pilotCall($cfg, 'draft_get', ['id' => $other])['error']), 'Foreign draft or article hidden');
    expect(isset(pilotCall($cfg, 'draft_update', ['id' => $other, 'revision' => 1, 'title' => 'Denied'])['error']), 'Foreign draft or article protected');
}
q("UPDATE posts SET title = 'Edición del CMS' WHERE id = ?", [$id]);
expect(isset(pilotCall($cfg, 'draft_update', ['title' => 'Stale', 'revision' => 2, 'id' => $id])['error']), 'CMS edit invalidates revision');

// An audit write failure rolls back the post, its revision, and all prior audit entries in the transaction.
$before = row('SELECT * FROM posts WHERE id = ?', [$id]);
db()->exec("CREATE TRIGGER reject_pilot_audit BEFORE INSERT ON audit_log
    WHEN NEW.action = 'mcp.pilot.update' BEGIN SELECT RAISE(ABORT, 'fixture failure'); END");
expect(isset(pilotCall($cfg, 'draft_update', ['title' => 'Rollback', 'revision' => 3, 'id' => $id])['error']), 'Injected failure reported');
expect($before === row('SELECT * FROM posts WHERE id = ?', [$id]), 'Failed write rolled back');
expect(val('SELECT revision FROM mcp_pilot_drafts WHERE post_id = ?', [$id]) === 3, 'Revision rolled back');
db()->exec('DROP TRIGGER reject_pilot_audit');

$updated = success(pilotCall($cfg, 'draft_update', ['id' => $id, 'revision' => 3, 'content' => "## Segunda revisión\n\nTexto sintético."]));
expect($updated['revision'] === 4 && $updated['content'] === "## Segunda revisión\n\nTexto sintético."
    && $updated['title'] === 'Edición del CMS' && $updated['seo']->description === 'Descripción', 'Markdown-only patch preserves title and SEO');
$snapshot = $fixture . '/pilot-recovery.sqlite';
q('VACUUM INTO ?', [$snapshot]);
$recovered = new PDO('sqlite:' . $snapshot, null, null, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
$stmt = $recovered->prepare('SELECT p.title, p.content, p.status, d.revision
    FROM posts p JOIN mcp_pilot_drafts d ON d.post_id = p.id WHERE p.id = ?');
$stmt->execute([$id]);
expect($stmt->fetch(PDO::FETCH_ASSOC) === [
    'title' => 'Edición del CMS', 'content' => "## Segunda revisión\n\nTexto sintético.", 'status' => 'draft', 'revision' => 4,
], 'Isolated recovery preserves content, ownership and revision');
expect($recovered->query('PRAGMA integrity_check')->fetchAll(PDO::FETCH_COLUMN) === ['ok'], 'Recovery integrity');
expect($recovered->query('PRAGMA foreign_key_check')->fetchAll() === [], 'Recovery foreign keys');

q("UPDATE posts SET status = 'published', published_at = ? WHERE id = ?", [now(), $id]);
q("UPDATE posts SET status = 'draft', published_at = NULL WHERE id = ?", [$id]);
expect(isset(pilotCall($cfg, 'draft_update', ['id' => $id, 'revision' => 6, 'title' => 'Denied'])['error']), 'Prior publication is permanent');
q('DELETE FROM posts WHERE id = ?', [$id]);
expect(isset(pilotCall($cfg, 'draft_create', $request)['error']), 'Deleted draft key cannot recreate it');

q('UPDATE tokens SET revoked_at = ? WHERE id = ?', [now(), $pilotId]);
expect(!mcp_pilot_authorized($cfg, $claims, $now), 'Local revocation rejects valid OAuth claims');
expect(isset(pilotCall($cfg, 'draft_create', ['request_key' => 'synthetic-key-0002'] + $request)['error']), 'Local revocation checked inside the transaction');
expect(mcp_chatgpt_binding(['token_id' => $readId] + $cfg) !== null, 'Other binding survives revocation');
expect(rows('SELECT * FROM site_publish ORDER BY site_id') === $publisher, 'Publisher rows unchanged');
if ($production) {
    expect(rows('SELECT * FROM posts WHERE id <= ? ORDER BY id', [$maxOriginalId]) === $originalPosts, 'Production snapshot posts unchanged');
    expect($publisher === $originalPublisher, 'Production snapshot publisher unchanged');
    echo "Production snapshot original posts and publisher unchanged\n";
}
expect(rows($outsideQuery, $outsideIds) === $outside && rows('SELECT * FROM pages ORDER BY id') === $pages, 'Unrelated content unchanged');
expect(val("SELECT COUNT(*) FROM audit_log WHERE action = 'mcp.pilot.create' AND actor_id = ?", [$pilotId]) === 1, 'One audited create');
expect(val("SELECT COUNT(*) FROM audit_log WHERE action = 'mcp.pilot.update' AND actor_id = ?", [$pilotId]) === 2, 'Only accepted updates audited in SQLite');
expect(val("SELECT COUNT(*) FROM audit_log WHERE action = 'mcp.pilot.replay' AND actor_id = ?", [$pilotId]) === 2, 'Retry audit');
expect(db()->query('PRAGMA integrity_check')->fetchAll(PDO::FETCH_COLUMN) === ['ok'], 'SQLite integrity');
expect(db()->query('PRAGMA foreign_key_check')->fetchAll() === [], 'SQLite foreign keys');
echo "MCP isolated pilot OK: permissions, concurrency, retries, rollback, revocation, publisher and SQLite\n";
