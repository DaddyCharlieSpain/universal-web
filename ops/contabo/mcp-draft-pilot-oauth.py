#!/usr/bin/env python3
"""Verify the draft pilot against disposable objects in Keycloak staging."""
from contextlib import closing
from hashlib import sha256
from html.parser import HTMLParser
from http.cookiejar import CookieJar, DefaultCookiePolicy
import base64
import json
import os
from pathlib import Path
import re
import runpy
import secrets
import shutil
import socket
import sqlite3
import subprocess
import tempfile
import time
from urllib.parse import parse_qs, quote_plus, urlencode, urljoin, urlsplit
from urllib.error import HTTPError
from urllib.request import HTTPCookieProcessor, ProxyHandler, Request, build_opener


ROOT = Path(__file__).resolve().parents[2]
COMMON = runpy.run_path(str(Path(__file__).with_name("mcp-oauth-drill.py")))
LAB, REALM, ISSUER, HOST = (COMMON[key] for key in ("LAB", "REALM", "ISSUER", "MCP_HOST"))
require, log, request = (COMMON[key] for key in ("require", "log", "request"))
PATH = "/mcp/draft-pilot"
RESOURCE = f"https://{HOST}{PATH}"
CLIENT = "chatgpt-uw-draft-pilot-staging"
SCOPES = "uw:read uw:drafts:write"
CALLBACK = "http://127.0.0.1:18939/oauth-pilot-callback"
PROTOCOL = f"{ISSUER}/protocol/openid-connect"
KEYCLOAK_LOOPBACK = "http://127.0.0.1:8180"
AUTH_HOST = urlsplit(ISSUER).hostname
PROXY_HEADERS = {
    "Host": AUTH_HOST, "X-Forwarded-Host": AUTH_HOST,
    "X-Forwarded-Proto": "https", "X-Forwarded-Port": "443",
}
FORM_HEADERS = {**PROXY_HEADERS, "Content-Type": "application/x-www-form-urlencoded"}


class LoginForm(HTMLParser):
    def __init__(self):
        super().__init__()
        self.action = None

    def handle_starttag(self, tag, attrs):
        fields = dict(attrs)
        if tag == "form" and fields.get("id") == "kc-form-login":
            self.action = fields.get("action")


def b64url(value):
    return base64.urlsafe_b64encode(value).decode().rstrip("=")


def loopback(public_uri):
    require(public_uri.startswith(ISSUER + "/"), "oauth_unexpected_realm")
    uri = urlsplit(public_uri)
    return KEYCLOAK_LOOPBACK + uri.path + ("?" + uri.query if uri.query else "")


def open_step(browser, req):
    try:
        return browser.open(req, timeout=10)
    except HTTPError as error:
        return error


def oauth_error(fields):
    error = fields.get("error")
    if error in ("invalid_request", "invalid_scope", "invalid_client", "invalid_grant",
                 "login_required", "access_denied", "unauthorized_client", "invalid_target"):
        return error
    return "other" if error else "-"


def issue(username, password, client_secret):
    # Keycloak sees its usual HTTPS origin via the trusted local proxy headers.
    # This opener only delivers requests to loopback and never follows redirects.
    cookies = CookieJar(policy=DefaultCookiePolicy(secure_protocols=("http",)))
    browser = build_opener(ProxyHandler({}), HTTPCookieProcessor(cookies), COMMON["NoRedirect"]())
    state, verifier = secrets.token_urlsafe(24), secrets.token_urlsafe(48)
    auth_uri = PROTOCOL + "/auth?" + urlencode({
        "client_id": CLIENT, "redirect_uri": CALLBACK, "response_type": "code",
        "scope": "openid " + SCOPES, "state": state, "resource": RESOURCE,
        "code_challenge_method": "S256", "code_challenge": b64url(sha256(verifier.encode()).digest()),
    })
    with closing(open_step(browser, Request(loopback(auth_uri), headers=PROXY_HEADERS))) as response:
        log("authorization_login_page", transport="loopback", http=response.status)
        require(response.status == 200, "keycloak_login_page_unexpected")
        form = LoginForm()
        form.feed(response.read(262144).decode())
    require(bool(form.action), "keycloak_login_form_missing")
    action = urljoin(auth_uri, form.action)
    require(action.startswith(ISSUER + "/login-actions/authenticate?"), "keycloak_login_action_unexpected")
    req = Request(loopback(action), data=urlencode({"username": username, "password": password}).encode(),
                  headers=FORM_HEADERS)
    with closing(open_step(browser, req)) as result:
        destination = result.headers.get("Location", "")
        callback = destination.startswith(CALLBACK + "?")
        log("authorization_login_submit", transport="loopback", http=result.status, callback=callback)
        require(result.status in (302, 303) and callback, "disposable_login_not_completed")
    fields = parse_qs(urlsplit(destination).query)
    if "error" in fields:
        log("authorization_callback", oauth_error=oauth_error({"error": fields["error"][0]}))
    require(fields.get("state") == [state] and len(fields.get("code", [])) == 1, "oauth_callback_invalid")
    require(fields.get("iss", [ISSUER]) == [ISSUER], "oauth_callback_issuer_invalid")
    status, payload = request(loopback(PROTOCOL + "/token"), urlencode({
        "grant_type": "authorization_code", "client_id": CLIENT, "client_secret": client_secret,
        "code": fields["code"][0], "redirect_uri": CALLBACK, "code_verifier": verifier, "resource": RESOURCE,
    }).encode(), FORM_HEADERS)
    token = payload.get("access_token")
    log("authorization_code", transport="loopback", pkce="S256", http=status, oauth_error=oauth_error(payload))
    require(status == 200 and isinstance(token, str), "authorization_code_exchange_failed")
    return token


FIXTURE = r"""
require $argv[1] . '/app/bootstrap.php';
require $argv[1] . '/app/mcp-draft-pilot.php';
$input = json_decode(stream_get_contents(STDIN), true, flags: JSON_THROW_ON_ERROR);
$site = uw_install([
    'site_name' => 'Universal Web MCP Lab', 'domain' => 'localhost',
    'admin_name' => 'Synthetic', 'admin_email' => 'fixture@example.invalid',
    'admin_password' => bin2hex(random_bytes(24)), 'timezone' => 'UTC',
])['site'];
if ($site['slug'] !== MCP_PILOT_SITE || UW_VERSION !== '0.5.1' || UW_SCHEMA !== 15) exit(1);
db()->exec(file_get_contents($argv[1] . '/ops/contabo/mcp-draft-pilot.sql'));
$user = insert('users', ['email' => 'oauth-pilot@example.invalid', 'name' => 'Synthetic binding',
    'password_hash' => '!', 'created_at' => now()]);
insert('site_users', ['site_id' => $site['id'], 'user_id' => $user, 'role' => 'editor']);
$id = insert('tokens', ['site_id' => $site['id'], 'name' => MCP_PILOT_BINDING, 'prefix' => 'oauth',
    'token_hash' => bin2hex(random_bytes(32)), 'scopes' => 'read', 'created_by' => $user, 'created_at' => now()]);
$config = ['enabled' => true, 'token_id' => $id] + $input
    + require $argv[1] . '/ops/contabo/mcp-draft-pilot.config.example.php';
if (mcp_pilot_config($config) === null) exit(1);
if (file_put_contents($argv[2], '<?php return ' . var_export($config, true) . ';', LOCK_EX) === false) exit(1);
"""


def main():
    os.umask(0o077)
    require(ROOT.is_relative_to(LAB.parent.resolve()), "checkout_not_under_staging")
    admin_bins = list(LAB.parent.glob("**/keycloak-26.8.2/bin/kcadm.sh"))
    require(len(admin_bins) == 1, "unique_staging_kcadm_required")
    php = shutil.which("php")
    require(bool(php), "php_required")
    with tempfile.TemporaryDirectory(prefix="uw-mcp-pilot.", dir=LAB) as directory:
        work = Path(directory).resolve()
        data = work / "data"
        data.mkdir()
        env = {**os.environ, "UW_DATA": str(data), "UW_MCP_PILOT_HOME": str(work)}
        credentials = work / "kcadm.config"
        server = None
        owned = []

        def admin(verb, endpoint, *args, payload=None):
            cmd = [str(admin_bins[0]), verb, endpoint, "-r", REALM, *args, "--config", str(credentials)]
            if payload is not None:
                cmd.extend(("-f", "-"))
            proc = subprocess.run(cmd, input=json.dumps(payload) if payload is not None else "",
                                  text=True, capture_output=True, timeout=30)
            require(proc.returncode == 0, "staging_kcadm_" + verb + "_failed")
            return proc.stdout.strip()

        def create(collection, obj, label):
            object_id = admin("create", collection, "-i", payload=obj)
            require(bool(object_id), "disposable_" + label + "_id_missing")
            owned.append((collection + "/" + object_id, label))
            return object_id

        def state():
            path = data / "universal.sqlite"
            with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
                require(db.execute("PRAGMA integrity_check").fetchall() == [("ok",)], "fixture_integrity")
                require(not db.execute("PRAGMA foreign_key_check").fetchall(), "fixture_foreign_keys")
                publisher = db.execute("SELECT * FROM site_publish ORDER BY site_id").fetchall()
                published = db.execute("SELECT * FROM posts WHERE status = 'published' ORDER BY id").fetchall()
                return publisher, published, sha256("\n".join(db.iterdump()).encode()).digest()

        try:
            with open("/dev/tty") as tty:
                subprocess.run([str(admin_bins[0]), "config", "credentials", "--server", "http://127.0.0.1:8180",
                                "--realm", "master", "--user", "staging-admin", "--config", str(credentials)],
                               stdin=tty, check=True, timeout=90)
            for name in (CLIENT, RESOURCE):
                matches = json.loads(admin("get", "clients", "-q", f"clientId={name}", "--fields", "clientId"))
                require(not any(item.get("clientId") == name for item in matches), "pilot_client_already_exists")
            scopes = {entry["name"]: entry["id"] for entry in
                      json.loads(admin("get", "client-scopes", "--fields", "id,name"))}
            require({"basic", *SCOPES.split()} <= scopes.keys(), "staging_scopes_missing")
            shared = {
                "protocol": "openid-connect", "enabled": True, "clientAuthenticatorType": "client-secret",
                "publicClient": False, "implicitFlowEnabled": False, "directAccessGrantsEnabled": False,
                "serviceAccountsEnabled": False, "fullScopeAllowed": False,
                "defaultClientScopes": ["basic"], "optionalClientScopes": [],
            }
            client_id = create("clients", {
                **shared, "clientId": CLIENT, "standardFlowEnabled": True, "redirectUris": [CALLBACK],
                "consentRequired": False, "attributes": {"pkce.code.challenge.method": "S256",
                    "access.token.lifespan": "120", "resource_url": RESOURCE},
            }, "pkce_client")
            introspector_id = create("clients", {
                **shared, "clientId": RESOURCE, "standardFlowEnabled": False, "attributes": {"resource_url": RESOURCE},
            }, "introspector")
            for scope in SCOPES.split():
                admin("update", f"clients/{client_id}/optional-client-scopes/{scopes[scope]}", "-n")
            admin("create", f"clients/{client_id}/protocol-mappers/models", payload={
                "name": "Draft pilot audience", "protocol": "openid-connect", "protocolMapper": "oidc-audience-mapper",
                "config": {"included.custom.audience": RESOURCE, "access.token.claim": "true", "introspection.token.claim": "true"},
            })
            username = "uw-pilot-" + secrets.token_hex(8)
            password = "Aa1!" + secrets.token_urlsafe(24)
            user_id = create("users", {
                "username": username, "email": username + "@example.invalid", "emailVerified": True, "enabled": True,
                "firstName": "Synthetic", "lastName": "Pilot", "requiredActions": [],
                "credentials": [{"type": "password", "value": password, "temporary": False}],
            }, "user")
            log("disposable_staging_objects", created="OK")
            client_secret = json.loads(admin("get", f"clients/{client_id}/client-secret"))["value"]
            inspection_secret = json.loads(admin("get", f"clients/{introspector_id}/client-secret"))["value"]
            proc = subprocess.run([php, "-r", FIXTURE, str(ROOT), str(work / "config.php")],
                                  input=json.dumps({"subject": user_id, "introspection_secret": inspection_secret}),
                                  text=True, capture_output=True, env=env, timeout=30)
            require(proc.returncode == 0, "synthetic_fixture_failed")
            before = state()
            (work / "enabled").touch()
            with socket.socket() as sock:
                sock.bind(("127.0.0.1", 0))
                port = sock.getsockname()[1]
            with (work / "server.log").open("wb") as error_log:
                server = subprocess.Popen([php, "-S", f"127.0.0.1:{port}",
                                           str(ROOT / "ops/contabo/mcp-draft-pilot-router.php")],
                                          env=env, stdout=error_log, stderr=error_log)
            for _ in range(40):
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                        break
                except OSError:
                    time.sleep(0.1)
            else:
                raise RuntimeError("pilot_loopback_not_ready")

            def inspect(token, local=False):
                authorization = base64.b64encode((quote_plus(RESOURCE) + ":" + quote_plus(inspection_secret)).encode()).decode()
                url = PROTOCOL + "/token/introspect"
                headers = {"Content-Type": "application/x-www-form-urlencoded", "Authorization": "Basic " + authorization}
                if local:
                    url = loopback(url)
                    headers.update(PROXY_HEADERS)
                return request(url,
                               urlencode({"token": token, "token_type_hint": "access_token"}).encode(),
                               headers)

            def call(token, tool, args):
                return request(f"http://127.0.0.1:{port}{PATH}", json.dumps({
                    "jsonrpc": "2.0", "id": 1, "method": "tools/call",
                    "params": {"name": tool, "arguments": args},
                }).encode(), {"Host": HOST, "Content-Type": "application/json", "Authorization": "Bearer " + token})

            token = issue(username, password, client_secret)
            status, claims = inspect(token)
            scope_ok = set(SCOPES.split()) <= set(claims.get("scope", "").split())
            aud = claims.get("aud", [])
            audience_ok = RESOURCE in ([aud] if isinstance(aud, str) else aud)
            identity_ok = (claims.get("sub"), claims.get("client_id"), claims.get("iss")) == (user_id, CLIENT, ISSUER)
            log("pilot_introspection", http=status, active=claims.get("active"), audience=audience_ok, scopes=scope_ok, identity=identity_ok)
            if status != 200:
                local_status, local_claims = inspect(token, local=True)
                log("pilot_introspection_loopback", http=local_status, active=local_claims.get("active"),
                    oauth_error=oauth_error(local_claims))
            require(status == 200 and claims.get("active") is True and scope_ok and audience_ok and identity_ok,
                    "pilot_introspection_invalid")
            status, result = call(token, "draft_create", {
                "request_key": "oauth-" + secrets.token_hex(12), "title": "Ensayo OAuth aislado",
                "content": "Datos sintéticos de staging", "seo": {"noindex": True},
            })
            post = result.get("result", {}).get("structuredContent", {}).get("post", {})
            valid = status == 200 and post.get("status") == "draft" and post.get("revision") == 1 and isinstance(post.get("id"), int)
            log("pilot_create", http=status, authorized=valid)
            require(valid, "authenticated_pilot_operation_failed")
            written = state()
            require(written[:2] == before[:2] and written[2] != before[2], "synthetic_publisher_or_content_changed")
            with closing(sqlite3.connect((data / "universal.sqlite").as_uri() + "?mode=ro", uri=True)) as db:
                audit = db.execute("SELECT id FROM audit_log WHERE action = 'mcp.pilot.create' AND target = ?",
                                   (str(post["id"]),)).fetchall()
                require(len(audit) == 1, "pilot_audit_missing")
            log("pilot_audit", post_id=post["id"], event_id=audit[0][0], published="UNCHANGED", publisher="UNCHANGED")

            user_sessions = f"users/{user_id}/sessions"
            sessions = json.loads(admin("get", user_sessions))
            require(len(sessions) == 1, "disposable_session_not_unique")
            session = sessions[0]
            session_id = session.get("id", "")
            token_session = claims.get("sid") or claims.get("session_state")
            require(session.get("userId") == user_id
                    and re.fullmatch(r"[a-zA-Z0-9_-]{1,128}", session_id) is not None
                    and (token_session is None or token_session == session_id),
                    "disposable_session_identity_mismatch")
            admin("delete", f"sessions/{session_id}")
            require(json.loads(admin("get", user_sessions)) == [], "disposable_session_not_removed")
            log("disposable_session_revocation", removed="OK")
            status, revoked = inspect(token)
            log("revoked_session_introspection", http=status, active=revoked.get("active"))
            require(status == 200 and revoked.get("active") is False, "revoked_session_still_active")
            status, _ = call(token, "draft_get", {"id": post["id"]})
            log("revoked_session_mcp", http=status)
            require(status == 401 and time.time() < claims["exp"], "revoked_session_not_rejected_before_expiry")
            require(state() == written, "revoked_request_changed_fixture")
            (work / "enabled").unlink()
            status, _ = call(token, "draft_get", {"id": post["id"]})
            log("pilot_disabled", http=status)
            require(status == 404, "pilot_disabled_endpoint_responds")
        finally:
            if server is not None:
                server.terminate()
                try:
                    server.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()
            failed = False
            for endpoint, label in reversed(owned):
                try:
                    admin("delete", endpoint)
                    log("cleanup", object=label, result="OK")
                except Exception:
                    failed = True
                    log("cleanup", object=label, result="FAIL", staging_resource=endpoint)
            require(not failed, "staging_cleanup_incomplete")
    log("pilot_oauth_staging", result="OK")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        log("pilot_oauth_staging", result="FAIL", kind=type(error).__name__,
            check=str(error) if type(error) is RuntimeError else "see_previous_stage")
        raise SystemExit(1) from None
