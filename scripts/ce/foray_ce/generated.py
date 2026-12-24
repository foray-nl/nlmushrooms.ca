"""Pages the static build generates from data files, so they are not in layout/site-nav.yml.

Foray year pages, Omphalina volume and issue pages and contributor pages are discovered from the built HTML: the
breadcrumb gives the name and parent, the head gives the description. Reusable for any static-site migration whose
generated pages carry a breadcrumb and a meta description.
"""
import glob
import html
import os
import re

PATTERNS = ("foray_[0-9]*.html", "omphalina/**/*.html", "contributors/**/index.html")
BREADCRUMB = re.compile(r'<ol class="breadcrumb">(.*?)</ol>', re.S)
CRUMB_LINK = re.compile(r'<a href="([^"]*)"')
ACTIVE = re.compile(r'breadcrumb-item active"[^>]*>(.*?)</li>', re.S)
DESCRIPTION = re.compile(r'<meta name="description" content="([^"]*)"')


def href_file(href, home):
    """A breadcrumb href -> the file it names ('/' is home, a trailing slash is a directory index)."""
    path = href.lstrip("/")
    if not path:
        return home
    return path + "index.html" if path.endswith("/") else path


def fixed_path(rel):
    """Directory pages keep their static address: omphalina/volume-2/index.html -> omphalina/volume-2."""
    return re.sub(r"(/index)?\.html$", "", rel)


def read_page(root, rel, home):
    with open(os.path.join(root, rel), encoding="utf-8") as handle:
        text = handle.read()
    crumbs, active = BREADCRUMB.search(text), ACTIVE.search(text)
    description = DESCRIPTION.search(text)
    if not (crumbs and active and description):
        return None
    links = CRUMB_LINK.findall(crumbs.group(1))
    page = {"file": rel, "name": html.unescape(active.group(1).strip()), "generated": True,
            "parent": href_file(links[-1], home) if links else home,
            "description": html.unescape(description.group(1))}
    if "/" in rel:
        page["fixed_path"] = fixed_path(rel)
    return page


def discover(root, registered, home):
    """Generated pages not already in the registry, parents before children."""
    found = []
    for pattern in PATTERNS:
        for full in glob.glob(os.path.join(root, pattern), recursive=True):
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            if rel not in registered:
                page = read_page(root, rel, home)
                if page:
                    found.append(page)
    return sorted(found, key=lambda p: (p["file"].count("/"), not p["file"].endswith("index.html"), p["file"]))


def clean_body(body):
    """Drop script-only controls; tab panes become plain sections so every panel is readable without them."""
    body = re.sub(r'<ul class="nav nav-tabs".*?</ul>', "", body, flags=re.S)
    body = re.sub(r'<div class="pdf-reader"[^>]*>.*?</div>', "", body, flags=re.S)
    body = re.sub(r'class="tab-pane(?: active)?"', 'class="issue-section"', body)
    # A picture link that only repeats the title link beside it is hidden from assistive tech on the static site.
    # The sanitizer drops tabindex, which would leave a focusable hidden link, so keep the wrapper and drop the link.
    body = re.sub(r'<a class="([^"]*)"[^>]*tabindex="-1"[^>]*>(.*?)</a>', r'<span class="\1">\2</span>', body, flags=re.S)
    return re.sub(r'\s(?:data-[\w-]+|role="tabpanel"|tabindex="0")(?:="[^"]*")?', "", body)
