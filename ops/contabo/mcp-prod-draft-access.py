#!/usr/bin/env python3
"""Apply or revert the two approved exact Cloudflare Access exceptions."""
from argparse import ArgumentParser
from copy import deepcopy
from getpass import getpass
import json
from pathlib import Path
import re
import subprocess
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

ACCOUNT = "5429bf7f0e7f134b6cbfed1ffb163256"
APP = "b96985b9-4f7f-4c85-b05f-c24ae02cae2b"
READER = "2a603b3c-1a7e-457b-bff4-aa937775fa16"
POLICY = "1fe1e90c-cdea-4beb-ac8b-39d476e7b4f5"
HOST = "cms.carlosbarcelo.es"
LOGIN_HOST = "manualesqr.cloudflareaccess.com"
API = f"https://api.cloudflare.com/client/v4/accounts/{ACCOUNT}/access/apps"
PILOT = "/mcp/draft-pilot"
META = "/.well-known/oauth-protected-resource"
EXCEPTIONS = [{"behavior": "public", "path_pattern": path} for path in (PILOT, META + PILOT)]
WRITABLE = set(("allowed_idps app_launcher_visible auto_redirect_to_identity destinations domain "
                "eager_redirect_cookie_setting enable_binding_cookie http_only_cookie_attribute name "
                "options_preflight_bypass policies session_duration tags type").split())
METADATA = {"aud", "created_at", "id", "uid", "updated_at", "self_hosted_domains"}


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


HTTP = build_opener(NoRedirect())


def require(condition, label):
    if not condition:
        raise RuntimeError(label)


def request(url, method="GET", headers=None, data=None):
    try:
        return HTTP.open(Request(url, data=data, headers=headers or {}, method=method), timeout=10)
    except HTTPError as error:
        return error


def api(token, app=APP, payload=None):
    headers = {"Authorization": f"Bearer {token}", "Accept": "application/json"}
    if payload is not None:
        headers["Content-Type"] = "application/json"
    method = "GET" if payload is None else "PUT"
    with request(f"{API}/{app}", method, headers, None if payload is None else json.dumps(payload).encode()) as response:
        try:
            doc = json.load(response)
        except ValueError:
            doc = {}
        errors = [item["code"] for item in doc.get("errors", []) if isinstance(item.get("code"), int)]
        require(response.code == 200 and doc.get("success") is True
                and isinstance(doc.get("result"), dict), f"api_{method.lower()}_http={response.code} codes={errors}")
        return doc["result"]


def comparable(app):
    app = deepcopy(app)
    app.pop("updated_at", None)
    for dest in app.get("destinations", []):
        dest["overrides"] = sorted(dest.get("overrides") or [], key=lambda rule: rule["path_pattern"])
    return app


def baseline(snapshot):
    require(snapshot.get("id") == APP and snapshot.get("name") == "cms"
            and snapshot.get("type") == "self_hosted" and snapshot.get("domain") == HOST, "unexpected_app")
    require(set(snapshot) <= WRITABLE | METADATA, "unexpected_app_fields")
    destinations = snapshot.get("destinations", [])
    require(len(destinations) == 1 and destinations[0].get("uri") == HOST
            and destinations[0].get("type") == "public" and not destinations[0].get("overrides"), "unexpected_destination")
    policies = snapshot.get("policies", [])
    require(len(policies) == 1 and policies[0].get("id") == POLICY
            and policies[0].get("decision") == "allow", "unexpected_admin_policy")
    return comparable(snapshot)


def payload(app):
    body = {key: value for key, value in app.items() if key in WRITABLE}
    policy = app["policies"][0]
    body["policies"] = [{"id": POLICY, **({"precedence": policy["precedence"]} if policy.get("precedence") is not None else {})}]
    return body


def edge_response(method, path):
    command = ["curl", "--disable", "--silent", "--show-error", "--max-time", "10",
               "--request", method, "--output", "/dev/null", "--dump-header", "-"]
    if method == "POST":
        command.extend(("--header", "Content-Length: 0"))
    result = subprocess.run(command + [f"https://{HOST}{path}"], capture_output=True, text=True)
    if result.returncode:
        return f"curl_{result.returncode}", {}
    status, headers = "missing", {}
    for line in result.stdout.splitlines():
        match = re.match(r"^HTTP/[\d.]+\s+(\d{3})\b", line)
        if match:
            status, headers = int(match[1]), {}
        elif ":" in line:
            key, value = line.split(":", 1)
            headers[key.lower()] = value.strip()
    return status, headers


def edge_status(public):
    for method, path, expected in (
        ("POST", PILOT, 404 if public else 302),
        ("GET", META + PILOT, 404 if public else 302),
        ("GET", PILOT + "/scope-check", 302),
        ("GET", META + PILOT + "/scope-check", 302),
        ("GET", "/admin", 302),
        ("GET", "/oidc-prod/admin/", 302),
        ("POST", "/mcp/chatgpt", 401),
        ("GET", META + "/mcp/chatgpt", 200),
    ):
        for attempt in range(3):
            actual, headers = edge_response(method, path)
            challenge = headers.get("www-authenticate", "").lower()
            location = urlsplit(headers.get("location", ""))
            valid = actual == expected
            if expected == 302:
                valid &= location.scheme == "https" and location.hostname == LOGIN_HOST and challenge.startswith("cloudflare-access")
            if expected == 401:
                valid &= challenge.startswith("bearer") and "uw:read" in challenge
            if expected == 404:
                valid &= not location.netloc and "no-store" in headers.get("cache-control", "").lower()
            if valid:
                break
            if attempt < 2:
                time.sleep(2)
        ray = headers.get("cf-ray", "")
        ray = ray if re.fullmatch(r"[a-zA-Z0-9-]{1,48}", ray) else "-"
        print(f"edge {method} {path} http={actual} cf_ray={ray}", flush=True)
        require(valid, f"unexpected_edge_response path={path}")


def main():
    parser = ArgumentParser()
    parser.add_argument("action", choices=("apply", "rollback"))
    parser.add_argument("snapshot", type=Path)
    args = parser.parse_args()
    before = baseline(json.loads(args.snapshot.read_text()))
    after = deepcopy(before)
    after["destinations"][0]["overrides"] = EXCEPTIONS
    after = comparable(after)
    start, target = (before, after) if args.action == "apply" else (after, before)
    token = getpass("Token API de Cloudflare: ").strip()
    require(re.fullmatch(r"[A-Za-z0-9._~-]+", token) is not None, "invalid_token_format")
    require(comparable(api(token)) == start, "live_configuration_differs_from_snapshot")
    reader = comparable(api(token, READER))
    edge_status(public=args.action == "rollback")
    require(comparable(api(token)) == start, "configuration_changed_during_preflight")
    try:
        api(token, payload=payload(target))
        require(comparable(api(token)) == target, "unexpected_access_configuration_after_put")
        require(comparable(api(token, READER)) == reader, "reader_configuration_changed")
        edge_status(public=args.action == "apply")
    except (RuntimeError, ValueError, URLError, TimeoutError) as error:
        print(f"access_{args.action}=UNVERIFIED error={error if type(error) is RuntimeError else type(error).__name__}", flush=True)
        current = comparable(api(token))
        if current == start:
            print("access_configuration=BASELINE")
        elif current == target:
            api(token, payload=payload(start))
            require(comparable(api(token)) == start, "automatic_reversal_unverified")
            print("access_automatic_reversal=OK")
        else:
            print(f"access_manual_review=REQUIRED snapshot={args.snapshot}")
        raise SystemExit(1) from None
    print(f"access_{args.action}=OK reader=UNCHANGED")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, OSError) as error:
        label = str(error) if type(error) is RuntimeError else type(error).__name__
        raise SystemExit(f"access_operation=FAIL error={label}") from None
