"""Redirect map: every old URL of the static site to its clean CE path (or a deliberate 404), one hop each."""
import hashlib
import os
import re
from urllib.parse import unquote

from . import site as sitelib

DEFAULT_UPLOAD_TEMPLATE = "/f/{slug}"


class RedirectError(Exception):
    pass


def target(prefix, path):
    base = "/" + prefix.strip("/") if prefix else ""
    return f"{base}/{path}" if path else (base or "/")


def netlify_rules(root):
    """The [[redirects]] tables of netlify.toml (flat string and integer keys; no TOML library needed)."""
    rules, current = [], None
    if not os.path.exists(os.path.join(root, "netlify.toml")):
        return rules
    with open(os.path.join(root, "netlify.toml"), encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if line.startswith("["):
                current = {} if line == "[[redirects]]" else None
                if current is not None:
                    rules.append(current)
                continue
            match = re.match(r'(\w+)\s*=\s*(?:"([^"]*)"|(\w+))\s*$', line)
            if current is not None and match:
                value = match.group(2) if match.group(2) is not None else match.group(3)
                current[match.group(1)] = int(value) if value.isdigit() else value
    return rules


def static_rules(root):
    """{from: (to, status)} from the build-generated `_redirects` file."""
    path = os.path.join(root, "_redirects")
    rules = {}
    if os.path.exists(path):
        with open(path, encoding="utf-8") as handle:
            for line in handle:
                fields = line.split()
                if len(fields) >= 2 and not line.startswith("#"):
                    rules[fields[0]] = (fields[1], int(fields[2]) if len(fields) > 2 else 301)
    return rules


def _page_for_old(site, to_path):
    name = unquote(to_path).lstrip("/")
    for candidate in (name, name + "index.html" if name.endswith("/") else name + "/index.html"):
        if candidate in site.pages:
            return candidate
    return None


def build(site, uploads, prefix="en", upload_template=DEFAULT_UPLOAD_TEMPLATE, include_images=False):
    """Return entries {from, to, status, kind, source}; raises RedirectError on conflicts or chains."""
    entries = []

    def add(src, dest, status, kind, source):
        if src == dest:
            return
        entries.append({"from": src, "to": dest, "status": status, "kind": kind, "source": source})

    for file in site.pages:
        dest = target(prefix, site.path(file))
        for old in site.old_paths(file):
            if old != "/":
                # A record page is built differently from the old page, so it is not compared with it.
                add(old, dest, 301, "record" if "record_path" in site.pages[file] else "page", file)
    files = {}
    for item in uploads:
        dest = upload_template.format(slug=item["slug"])
        files.update({form: dest for form in sitelib.url_forms("/" + item["path"])})

    def resolve(old):
        file = _page_for_old(site, old)
        return target(prefix, site.path(file)) if file else files.get(old)

    static = static_rules(site.root)
    for src, (to, status) in static.items():
        dest = resolve(to)
        if dest is None:
            raise RedirectError(f"_redirects rule {src} points at {to}, which is no page or file")
        add(src, dest, status, "static", "_redirects")
    for rule in netlify_rules(site.root):
        src, dest, status = rule["from"], rule.get("to"), rule.get("status", 301)
        if status == 404:
            kind = "archive" if src.startswith("/archive") else "tooling"
            add(src, None, 404, kind, "netlify.toml")
            continue
        # A rule may point at an address that itself redirects (the "current issue" link): go there in one hop.
        if dest in static:
            dest, status = static[dest]
        new = resolve(dest)
        if new is None:
            raise RedirectError(f"netlify rule {src} points at {dest}, which is not a registered page or file")
        add(src, new, status, "netlify", "netlify.toml")
    for item in uploads:
        if item["kind"] in ("image", "thumbnail") and not include_images:
            continue
        dest = upload_template.format(slug=item["slug"])
        for form in sitelib.url_forms("/" + item["path"]):
            add(form, dest, 301, "upload", item["path"])
    return validate(dedupe(entries))


def dedupe(entries):
    """Drop exact duplicates (same from and to); keep order of first appearance."""
    seen, out = set(), []
    for entry in entries:
        key = (entry["from"], entry["to"], entry["status"])
        if key not in seen:
            seen.add(key)
            out.append(entry)
    return out


def validate(entries):
    by_from = {}
    for entry in entries:
        if entry["from"] in by_from:
            raise RedirectError(f"conflicting rules for {entry['from']}: {by_from[entry['from']]['to']} vs {entry['to']}")
        by_from[entry["from"]] = entry
    for entry in entries:
        if entry["to"] and entry["to"] in by_from:
            raise RedirectError(f"redirect chain: {entry['from']} -> {entry['to']} -> {by_from[entry['to']]['to']}")
    return entries


def key(path):
    """Record keys may not hold spaces or percent signs, so redirects are keyed by a hash of the old path."""
    return hashlib.sha256(path.encode("utf-8")).hexdigest()[:16]


def records(entries):
    """Protocol record dicts for records/redirects.yml. The key is a stable hash; the CE Redirect type matches on the
    from_path attribute because a URL path is not a valid packet key. Exact paths only. A deliberate 404 is carried as
    410 (gone) with no target; from_path is unique case-insensitively, so later duplicates (after URL-decoding) are dropped."""
    out, seen = [], set()
    for e in entries:
        norm = unquote(e["from"]).lower().rstrip("/") or "/"
        if e["from"].endswith("/*") or norm in seen:
            continue
        seen.add(norm)
        gone = e["status"] == 404
        out.append({"key": key(e["from"]),
                    "attributes": {"from_path": e["from"], "to_path": None if gone else e["to"],
                                   "status": 410 if gone else e["status"], "active": True,
                                   "source": "seed", "note": f"{e['kind']}: {e['source']}"}})
    return out
