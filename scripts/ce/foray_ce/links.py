"""Rewrites relative links in page bodies to their clean CE targets.

The static site served every file from one flat root, so `current_issue.html` and `articles/x.pdf` worked from any
page. CE nests pages (/en/omphalina/...), which turns the same relative href into a wrong path. Each relative href is
resolved against the legacy site root and mapped to the page's CE path or the upload path. Links that match nothing are
left untouched and reported, never guessed. Reusable for any static-site migration: it needs only a page registry
(`site.pages`, `site.path`) and the upload inventory.
"""
import posixpath
import re
from urllib.parse import unquote, urlsplit

from . import redirects as redirectlib

ATTR = re.compile(r'(?P<pre>\b(?P<attr>href|src)=)(?P<q>["\'])(?P<url>[^"\']*)(?P=q)', re.I)
SKIP = ("#", "mailto:", "tel:", "//", "data:", "javascript:")


class Report:
    def __init__(self):
        self.rewritten = []
        self.unresolved = []
        self.images = []

    def summary(self):
        return {"rewritten": len(self.rewritten), "unresolved": len(self.unresolved), "inline_images": len(self.images)}


def legacy_path(url):
    """Legacy root-relative path of a relative href, or None when it is not a relative link."""
    if not url or url.startswith(SKIP) or "://" in url.split("?")[0].split("#")[0][:12] or url.startswith("/"):
        return None
    parts = urlsplit(url)
    if parts.scheme or not parts.path:
        return None
    return "/" + posixpath.normpath(unquote(parts.path)).lstrip("./").lstrip("/")


def make_rewriter(site, uploads, prefix="en", upload_template=redirectlib.DEFAULT_UPLOAD_TEMPLATE, report=None):
    pages = {"/" + f: redirectlib.target(prefix, site.path(f)) for f in site.pages}
    pages.update({"/" + f[: -len(".html")]: redirectlib.target(prefix, site.path(f)) for f in site.pages})
    pages.update({"/" + f[: -len("/index.html")]: redirectlib.target(prefix, site.path(f))
                  for f in site.pages if f.endswith("/index.html")})
    files = {"/" + u["path"]: upload_template.format(slug=u["slug"]) for u in uploads if u["status"] == "ok"}
    thumbs = {"/" + u["path"] for u in uploads if u.get("kind") == "thumbnail" and u["status"] == "ok"}
    report = report if report is not None else Report()

    def rewrite(html, page):
        def sub(match):
            url, attr = match.group("url"), match.group("attr").lower()
            legacy = legacy_path(url)
            if legacy is None:
                return match.group(0)
            if attr == "src" and legacy not in thumbs:
                report.images.append((page, url))
                return match.group(0)
            parts = urlsplit(url)
            query = parts.query
            if legacy.startswith("/assets/vendor/pdfjs") and query.startswith("file="):
                # The static reader viewer: link the file itself, keeping #page=N.
                legacy, query = unquote(query[len("file="):]), ""
            dest = pages.get(legacy) or files.get(legacy)
            if dest is None:
                report.unresolved.append((page, url))
                return match.group(0)
            dest += ("?" + query if query else "") + ("#" + parts.fragment if parts.fragment else "")
            report.rewritten.append((page, url, dest))
            return f"{match.group('pre')}{match.group('q')}{dest}{match.group('q')}"

        return ATTR.sub(sub, html)

    return rewrite, report
