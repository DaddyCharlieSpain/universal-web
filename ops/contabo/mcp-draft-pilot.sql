-- Apply explicitly to the isolated SQLite fixture with foreign_keys ON.
BEGIN IMMEDIATE;
CREATE TABLE mcp_pilot_drafts (
    site_id INTEGER NOT NULL REFERENCES sites(id) ON DELETE CASCADE,
    client_id TEXT NOT NULL,
    request_key TEXT NOT NULL,
    request_hash TEXT NOT NULL,
    post_id INTEGER UNIQUE REFERENCES posts(id) ON DELETE SET NULL,
    revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
    ever_published INTEGER NOT NULL DEFAULT 0 CHECK (ever_published IN (0, 1)),
    PRIMARY KEY (site_id, client_id, request_key)
);
CREATE TRIGGER mcp_pilot_post_revision AFTER UPDATE ON posts
WHEN EXISTS (SELECT 1 FROM mcp_pilot_drafts WHERE post_id = OLD.id)
BEGIN
    UPDATE mcp_pilot_drafts
    SET revision = revision + 1,
        ever_published = CASE
            WHEN OLD.status <> 'draft' OR NEW.status <> 'draft'
              OR OLD.published_at IS NOT NULL OR NEW.published_at IS NOT NULL
              OR OLD.site_id <> NEW.site_id THEN 1
            ELSE ever_published
        END
    WHERE post_id = OLD.id;
END;
COMMIT;
