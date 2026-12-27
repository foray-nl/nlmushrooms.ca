"""Seed packet for the foray site, following seed_packet_protocol.md (protocol 2.0, CE branch feat/seed-protocol-2-spec).

packet.yml, MANIFEST.json, one records/<type>.yml per record type and blobs/<sha256>. Every place where the
protocol or the CE models cannot carry the data is recorded in the gap log against the numbered deficiency list.
"""
import datetime as dt
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import urllib.parse
from zoneinfo import ZoneInfo

import yaml

from . import blocks as blocklib
from . import chrome as chromelib
from . import editor as editorlib
from . import generated as generatedlib
from . import links as linklib
from . import people as peoplelib
from . import publications as publicationlib
from . import redirects as redirectlib
from . import site as sitelib

PACKET_ID = "foray-nl-site"
COMMUNITY_KEY = "foray-nl"
# Tags and attributes the CE Html block sanitizer keeps (BLOCK_HTML_TAGS / BLOCK_HTML_ATTRIBUTES in blocks_helper.rb).
CE_TAGS = set("""p br strong em b i u s del ins mark small sub sup abbr cite q time address kbd samp var ul ol li dl dt dd a
span h1 h2 h3 h4 h5 h6 img figure figcaption blockquote pre code div nav section article aside header footer main details
summary hr table caption thead tbody tfoot tr th td colgroup col""".split())
CE_ATTRS = set("""href src alt width height loading decoding style title class target rel id role scope colspan rowspan
headers span open datetime cite lang dir start type""".split()) | {"aria-label", "aria-current", "aria-labelledby",
                                                                     "aria-describedby", "aria-hidden"}
VOID = {"br", "hr", "img", "input", "meta", "link", "source", "wbr", "area", "col"}
TAG = re.compile(r"<(/?)([a-zA-Z][a-zA-Z0-9]*)\b[^>]*?(/?)>")


class Gaps:
    """Collects gaps keyed by (deficiency number, id); repeated hits only raise the count."""

    def __init__(self):
        self.items = {}

    def add(self, deficiency, gap_id, message, count=1):
        key = (deficiency, gap_id)
        if key in self.items:
            self.items[key]["count"] += count
        else:
            self.items[key] = {"deficiency": deficiency, "id": gap_id, "message": message, "count": count}

    def as_list(self):
        return [self.items[k] for k in sorted(self.items)]


def ref(rtype, key):
    return f"{rtype}:{key}"


def record(key, attributes, translations=None, refs=None, files=None, position=None):
    out = {"key": key, "attributes": attributes}
    if translations:
        out["translations"] = translations
    if refs:
        out["refs"] = refs
    if files:
        out["files"] = files
    if position is not None:
        out["position"] = position
    return out


def locale_first(fields):
    """{'title': {'en': 'x'}} -> {'en': {'title': 'x'}} (the protocol keeps translations per locale)."""
    out = {}
    for name, per_locale in fields.items():
        for locale, value in per_locale.items():
            out.setdefault(locale, {})[name] = value
    return out


def page_key(site, file):
    return site.path(file) or "home"


def extract_body(html):
    """Inner HTML of div.page-body, or of <main> minus its breadcrumb nav (the home page has no page-body)."""
    start = re.search(r'<div class="page-body">', html)
    if start:
        return _inner(html, start.end(), "div")
    main = re.search(r"<main\b[^>]*>", html)
    if not main:
        return None
    inner = _inner(html, main.end(), "main")
    return re.sub(r"<!-- layout:breadcrumb -->.*?<!-- /layout:breadcrumb -->", "", inner, flags=re.S).strip()


# The static issue page's two tab panels, after clean_body has turned them into plain sections.
TAB_PANE = re.compile(r'<div class="issue-section" id="(overview|contributors)"[^>]*>')


def tab_segments(body):
    """[(tab label or None, html)] in page order; the whole body unlabelled when the page has no tab panels."""
    segments, done = [], 0
    for pane in TAB_PANE.finditer(body):
        inner, end = _element(body, pane.end(), "div")
        segments += [(None, body[done:pane.start()]), (pane.group(1).capitalize(), inner)]
        done = end
    return [(label, html) for label, html in segments + [(None, body[done:])] if html.strip()]


def _inner(html, pos, tag):
    return _element(html, pos, tag)[0]


def _element(html, pos, tag):
    """(inner HTML, offset after the closing tag) of the element whose content starts at pos."""
    depth = 1
    for match in TAG.finditer(html, pos):
        name = match.group(2).lower()
        if name != tag or match.group(3):
            continue
        depth += -1 if match.group(1) else 1
        if depth == 0:
            return html[pos:match.start()].strip(), match.end()
    return html[pos:].strip(), len(html)


def audit_body(html, page, gaps):
    """Report markup the CE Html block sanitizer would strip; the packet keeps it so the gap is visible."""
    for name in sorted({m.group(2).lower() for m in TAG.finditer(html)} - CE_TAGS):
        gaps.add(2, "html-block-tag-" + name, f"Html block sanitizer rejects <{name}>; used by {page}")
    attrs = {a.lower() for tag in re.findall(r"<[a-zA-Z][^>]*>", html) for a in re.findall(r"\s([a-zA-Z-]+)=", tag)}
    for attr in sorted(attrs - CE_ATTRS):
        gaps.add(2, "html-block-attr-" + attr, f"Html block sanitizer drops the {attr} attribute; used by {page}")


def file_entry(item, attachment):
    return {"attachment": attachment, "blob": f"blobs/{item['sha256']}", "filename": item["filename"],
            "content_type": item["content_type"], "checksum": item["sha256"]}


def register_blob(blobs, item, owner):
    """Record a file once by checksum; every record that names it shares the blob."""
    blobs.setdefault(item["sha256"], {"source": item["path"], "size": item["size"], "owner": owner,
                                      "media_type": item["content_type"]})


def build_uploads(site, uploads, gaps, blobs):
    """Upload records for documents, spreadsheets and list thumbnails. Other images ride on Image blocks."""
    recs = []
    owner = site.meta["organization"]["legal_name"]
    served = chrome_images(site, blocklib.resolver(uploads))
    for item in uploads:
        if item["status"] != "ok":
            gaps.add(3, "blob-" + item["status"], "File has no real bytes (git lfs pull or locate it)")
            continue
        if item["kind"] == "image" and item["path"] not in served:
            continue
        recs.append(record(item["slug"], {"privacy": "public"}, {"en": {"name": item["title"]}},
                           files=[file_entry(item, "file")]))
        register_blob(blobs, item, owner)
    big = [u for u in uploads if u["size"] > 10 * 1024 * 1024 and u["kind"] not in ("image", "thumbnail")]
    gaps.add(3, "blob-licence-unknown", "Manifest has owner and license per file; the licence of the foray images "
             "and documents is not recorded in the repository (owner set to the organization)",
             sum(1 for u in uploads if u["status"] == "ok"))
    if big:
        gaps.add(3, "blob-over-10mb", "Blobs over 10 MB (largest need streaming)", len(big))
    ods = [u for u in uploads if u["kind"] == "spreadsheet"]
    if ods:
        gaps.add(2, "spreadsheet-upload", "Confirm Upload accepts .xlsx (species_lists/Omphalina contents.xlsx)", len(ods))
    return recs


def add_inline_uploads(blocks, uploads, recs, blobs, owner):
    """A picture inside page text, or a link to one, uses /f/<slug>, so it needs its own upload record."""
    wanted = set(re.findall(r'(?:src|href)=\\?"/f/([A-Za-z0-9_.-]+)', json.dumps(blocks)))
    have = {r["key"] for r in recs}
    for item in uploads:
        if item["status"] == "ok" and item["slug"] in wanted - have:
            recs.append(record(item["slug"], {"privacy": "public"}, {"en": {"name": item["title"]}},
                               files=[file_entry(item, "file")]))
            register_blob(blobs, item, owner)


def seo_title(site, file):
    name = site.meta["name"]
    if file == site.home:
        return name
    parts = [site.pages[f].get("title") or site.pages[f]["name"] for f in reversed(site.chain(file))]
    return " | ".join(parts + [name])


def image_block(item, alt, blobs, owner, seen, css_class=None):
    """One Image block per (file, alt, class): reused by every page that shows that picture with that text."""
    register_blob(blobs, item, owner)
    base = f"image/{item['slug']}" + (f"/{css_class}" if css_class else "")
    key = base if seen.setdefault(base, alt) == alt else f"{base}-{hashlib.sha1(alt.encode()).hexdigest()[:6]}"
    attrs = {"type": "BetterTogether::Content::Image", "privacy": "public", "visible": True}
    if css_class:
        attrs["css_settings"] = {"css_classes": css_class}
    return key, record(key, attrs,
                       {"en": {"alt_text": alt}} if alt else None, files=[file_entry(item, "media")])


def editable_parts(fragment, resolve, uploads_by_slug, gaps, css_class=None, keep_pictures=False):
    """One Html fragment -> editor-safe text parts and picture parts; unchanged when the editor cannot express it."""
    fragment = inline_images(fragment, resolve)
    converted = editorlib.convert(fragment, keep_pictures)
    if converted is None:
        gaps.add(2, "html-block-kept", "Fragment holds a table, form or embed the editor cannot express")
        return [("html", fragment)]
    parts = []
    for segment in converted:
        names = " ".join(([css_class] if css_class else []) + segment[-1])
        if segment[0] == "text":
            parts.append(("text", segment[1], names))
            continue
        src = segment[1]
        item = uploads_by_slug.get(src[3:]) if src.startswith("/f/") else resolve(src)
        if item:
            parts.append(("image", blocklib.Image(urllib.parse.quote(item["path"]), segment[2], None), names))
        else:
            gaps.add(4, "editor-picture-unresolved", f"{src} is not an available upload")
    return parts


def home_parts(body, resolve, uploads_by_slug, gaps):
    """Each home panel is its own group of blocks, classed with the panel's name so the grid can place them."""
    parts = []
    for chunk in re.findall(r'<section class="panel [^"]+".*?</section>|<img class="photo"[^>]*>', body, re.S):
        name = "photo" if chunk.startswith("<img") else re.match(r'<section class="panel ([^" ]+)', chunk).group(1)
        parts.extend(editable_parts(chunk, resolve, uploads_by_slug, gaps, f"home-{name}", keep_pictures=True))
    return parts


# Lists replaced whole by a block: the foray directory is the platform's events, listed by an Events block.
CONTAINERS = {"foray-directory": ("events", "all")}


def card_parts(card, uploads_by_slug, gaps, resolve=lambda _src: None):
    """A card with a title and a named link is a Card block. A bare cover linking to an upload is one FileDownload.
    Any other card keeps its title, text, link and picture as editable text."""
    if card.title and card.link_text and card.href and resolve(card.image.src):
        return [("card_block", card)]
    slug = card.href[len("/f/"):].split("/")[0].split("?")[0] if card.href and card.href.startswith("/f/") else None
    if slug and slug in uploads_by_slug:
        return [("download", slug, card.label or uploads_by_slug[slug]["title"], card.text, card.image)]
    if not (card.title or card.body or card.link_text):
        return [("image", card.image)]
    words = [f"<h3>{html.escape(card.title)}</h3>" if card.title else "", f"<p>{html.escape(card.body)}</p>" if card.body else ""]
    if card.href:
        words.append(f'<p><a href="{html.escape(card.href)}">{html.escape(card.link_text or card.title)}</a></p>')
    width, height = card.size
    size = f' width="{width}" height="{height}"' if width and height else ""
    # The picture goes first: it floats beside its own card's words and starts below the card before.
    words.insert(0, f'<p><img src="{html.escape(card.image.src)}" alt=""{size}></p>')
    return [("html", "".join(words))]


# The static "Read online" button opens a viewer that CE does not serve; the reader block takes its place.
READER_LINK = re.compile(r'<a class="issue-button[^"]*" href="[^"]*?viewer\.html\?file=(/[^"#]+)[^"]*" '
                         r'data-reader="([^"]*)">.*?</a>\s*', re.S)


# The reader block has its own download button, so the page's link beside the old button is dropped.
READER_DOWNLOAD = re.compile(r'(<!--BLOCK:\d+-->)\s*<a class="issue-button" href="[^"]+\.pdf"[^>]*>.*?</a>', re.S)


def take_readers(body, page, resolve, gaps):
    """Swap each reader button whose PDF is in the packet for a marker the splitter turns into a reader block."""
    parts = []

    def take(match):
        item = resolve(match.group(1).lstrip("/"))
        if not item:
            gaps.add(4, "reader-without-file", f"{page}: {match.group(1)} is not an available upload")
            return match.group(0)
        parts.append(("reader", item["slug"], html.unescape(match.group(2))))
        return f"<!--BLOCK:{len(parts) - 1}-->"

    body = READER_LINK.sub(take, body)
    return READER_DOWNLOAD.sub(lambda m: m.group(1), body), parts


def page_parts(body, page, resolve, uploads_by_slug, gaps, lifted=None):
    """Body -> ordered block descriptors: ('html', str), ('image', Image), ('download', slug, label), ('gallery', [Image])."""
    parts = []
    for part in blocklib.split(body, resolve, CONTAINERS, lifted):
        kind, value = part[0], part[1]
        if kind == "card":
            parts.extend(card_parts(value, uploads_by_slug, gaps, resolve))
            continue
        if kind != "image":
            parts.append(part)
            continue
        slug = value.href[len("/f/"):].split("/")[0].split("?")[0] if value.href and value.href.startswith("/f/") else None
        if value.href and not slug:
            gaps.add(2, "image-link", "Image block has no link field, so a picture that linked to a page is a plain "
                     "picture (needs link_url on Image)")
        parts.append(("image", value))
        if slug and slug in uploads_by_slug:
            parts.append(("download", slug, value.alt or uploads_by_slug[slug]["title"], ""))
    grouped, run = [], []
    for part in parts + [("end",)]:
        if part[0] == "image" and not part[1].href:
            run.append(part[1])
            continue
        if len(run) > 1:
            grouped.append(("gallery", run))
        else:
            grouped.extend(("image", img) for img in run)
        run = []
        if part[0] != "end":
            grouped.append(part)
    return grouped


IMG_SRC = re.compile(r'(<img\b[^>]*?\bsrc=")([^"]+)(")')


def inline_images(body, resolve):
    """Point each picture that is in the packet at its upload."""
    def swap(match):
        item = resolve(match.group(2))
        return f"{match.group(1)}/f/{item['slug']}{match.group(3)}" if item else match.group(0)

    return IMG_SRC.sub(swap, body)


def chrome_images(site, resolve):
    """Paths of the pictures the home page and the banner load by URL, so they must be uploads."""
    with open(os.path.join(site.root, site.home), encoding="utf-8") as handle:
        html_text = handle.read()
    header = chromelib.read(html_text)
    sources = [m.group(2) for m in IMG_SRC.finditer(extract_body(html_text) or "")]
    if header.banner:
        sources.append(header.banner[0])
    return {item["path"] for item in map(resolve, sources) if item}


def section_of(site, file):
    """The page whose section menu this page shows, or None."""
    page = site.pages[file]
    if page.get("generated"):
        return None
    if page.get("subnav"):
        return file
    parent = page.get("parent")
    if parent and site.pages[parent].get("subnav") and not page.get("subnav_hidden"):
        return parent
    return None


def build_pages(site, uploads, gaps, blobs, rewrite=None):
    pages, blocks, page_blocks, order = [], [], [], {}
    published_at = source_commit(site.root)[1]
    owner = site.meta["organization"]["legal_name"]
    resolve = blocklib.resolver(uploads)
    uploads_by_slug = {u["slug"]: u for u in uploads if u["status"] == "ok" and u["kind"] not in ("image", "thumbnail")}
    all_slugs = {u["slug"]: u for u in uploads if u["status"] == "ok"}
    shared = {}
    for file, page in site.pages.items():
        if page.get("record_path"):
            continue  # a publication record page replaces it
        parent = page.get("parent")
        order[parent] = order.get(parent, 0) + 1
        key = page_key(site, file)
        if page.get("image"):
            gaps.add(2, "page-share-image", "Page share image is not carried yet (feature_image is in the registry)")
        if page.get("schema_type"):
            gaps.add(2, "page-schema-type", "Page has no per-page schema_type field (needs yield :structured_data)")
        # Nested pages carry their path as the slug (about/mission); the Page type has no parent reference.
        attrs = {"slug": key, "privacy": "public", "published_at": published_at,
                 "meta_description": page["description"]}
        with open(os.path.join(site.root, file), encoding="utf-8") as handle:
            body = extract_body(handle.read())
        # A body with its own heading must not get a second one from the page title.
        attrs["show_title"] = "<h1" not in (body or "")
        texts = {"title": page.get("title") or page["name"]}
        # CE appends the platform name, so the search title carries only the page and its sections.
        section_title = seo_title(site, file).removesuffix(f" | {site.meta['name']}")
        if section_title != texts["title"]:
            texts["seo_title"] = section_title
        refs = {"community": ref("community", COMMUNITY_KEY)}
        section = section_of(site, file)
        if section:
            attrs["section_nav_placement"] = "top"
            refs["sidebar_nav"] = ref("navigation_area", f"section-{page_key(site, section)}")
        pages.append(record(key, attrs, {"en": texts}, refs))
        if body is None:
            gaps.add(2, "page-without-main", f"{file} has no <main>")
            continue
        readers = []
        if page.get("generated"):
            body, readers = take_readers(body, file, resolve, gaps)
            body = generatedlib.clean_body(body)
        if rewrite:
            body = rewrite(body, file)
        audit_body(body, file, gaps)
        position = 0
        if file == site.home:
            parts = [(None, part) for part in home_parts(body, resolve, all_slugs, gaps)]
        else:
            parts = []
            for label, segment in tab_segments(body):
                for part in page_parts(segment, file, resolve, uploads_by_slug, gaps, readers):
                    if part[0] == "html":
                        parts.extend((label, p) for p in editable_parts(part[1], resolve, all_slugs, gaps))
                    else:
                        parts.append((label, part))
        # A foray year page shows its poster beside the text; the class lets the stylesheet place it there.
        poster = '<section class="poster"' in body
        for index, (tab, part) in enumerate(parts):
            css_class = "foray-poster" if poster and index == 0 and part[0] == "image" else None
            if not css_class and part[0] in ("text", "image") and len(part) > 2:
                css_class = part[2] or None
            bkey = emit_block(part, f"{key}.b{index}", blocks, shared, blobs, owner, resolve, css_class=css_class)
            if tab:
                label_tab(blocks, bkey, tab)
            page_blocks.append(record(f"{key}/{position}", {}, refs={"page": ref("page", key),
                                                                    "block": ref("content_block", bkey)},
                                      position=position))
            position += 1
    return pages, blocks, page_blocks


def label_tab(blocks, bkey, label):
    """Give a page's own block its tab label. A block shared between pages cannot carry one page's label."""
    block = next(b for b in reversed(blocks) if b["key"] == bkey)
    if not bkey.startswith("page/") and ".b" not in bkey:
        raise ValueError(f"shared block {bkey} cannot take the tab label {label}")
    block.setdefault("translations", {}).setdefault("en", {})["tab_label"] = label


def emit_block(part, bkey, blocks, shared, blobs, owner, resolve, css_class=None):
    """Append the block record(s) for one part; return the key of the block the page should show."""
    kind = part[0]
    if kind == "card_block":
        card = part[1]
        item = resolve(card.image.src)
        register_blob(blobs, item, owner)
        fields = {"heading": card.title, "link_url": card.href, "link_label": card.link_text,
                  **({"body_text": card.body} if card.body else {})}
        blocks.append(record(bkey, {"type": "BetterTogether::Content::CardBlock", "privacy": "public",
                                    "visible": True}, {"en": fields}, files=[file_entry(item, "media")]))
        return bkey
    if kind == "reader":
        blocks.append(record(bkey, {"type": "BetterTogether::Content::PdfReaderBlock", "privacy": "public",
                                    "visible": True}, {"en": {"label": part[2]}},
                             refs={"upload": ref("upload", part[1])}))
        return bkey
    if kind == "text":
        attrs = {"type": "BetterTogether::Content::RichText", "privacy": "public", "visible": True,
                 "css_settings": {"css_classes": f"my-2 {css_class}" if css_class else "my-2"}}
        blocks.append(record(bkey, attrs, {"en": {"content": part[1]}}))
        return bkey
    if kind == "html":
        blocks.append(record(bkey, {"type": "BetterTogether::Content::Html", "privacy": "public", "visible": True,
                                    "content_data": {"html_content": part[1]}}, {"en": {"content": part[1]}}))
        return bkey
    if kind == "events":
        blocks.append(record(bkey, {"type": "BetterTogether::Content::EventsBlock", "privacy": "public", "visible": True,
                                    "content_data": {"event_scope": part[1], "item_limit": 50,
                                                     "display_style": "grid", "card_image_shape": "portrait",
                                                     "show_hosts": "false", "show_privacy": "false",
                                                     "show_location": "true", "show_summary": "true"}}))
        return bkey
    if kind == "download":
        cover = part[4] if len(part) > 4 else None
        key = f"file/{part[1]}-{hashlib.sha1((part[2] + part[3]).encode()).hexdigest()[:6]}"
        if key not in shared:
            shared[key] = True
            fields = {"label": part[2], **({"description": part[3]} if part[3] else {})}
            files = []
            if cover:
                item = resolve(cover.src)
                register_blob(blobs, item, owner)
                files = [file_entry(item, "preview_image")]
            blocks.append(record(key, {"type": "BetterTogether::Content::FileDownloadBlock", "privacy": "public",
                                       "visible": True}, {"en": fields}, refs={"upload": ref("upload", part[1])},
                                 files=files or None))
        return key
    images = [part[1]] if kind == "image" else part[1]
    keys = []
    for img in images:
        key, rec = image_block(resolve(img.src), img.alt, blobs, owner, shared.setdefault("alts", {}), css_class)
        if key not in shared:
            shared[key] = True
            blocks.append(rec)
        keys.append(key)
    if kind == "image":
        return keys[0]
    blocks.append(record(bkey, {"type": "BetterTogether::Content::ImageGalleryBlock", "privacy": "public", "visible": True},
                         refs={"images": [ref("content_block", k) for k in keys]}))
    return bkey


def build_navigation(site, gaps, rewrite=None, prefix="en"):
    areas = [record("platform-header", {"visible": True}, {"en": {"name": "Header"}}),
             record("platform-footer", {"visible": True}, {"en": {"name": "Footer"}})]
    items = []
    with open(os.path.join(site.root, site.home), encoding="utf-8") as handle:
        header = chromelib.read(handle.read())
    rewrite = rewrite or (lambda text, _page: text)

    def entry(key, node, position, parent=None):
        attrs = {"item_type": "dropdown" if "children" in node else "link", "visible": True, "privacy": "public"}
        if "href" in node:
            href = node["href"]
            linked = f"/{prefix}" if href == "/" else rewrite(f'href="{href}"', site.home)[6:-1]
            if not linked.startswith(("/", "http")):
                gaps.add(2, "nav-unresolved", f"Menu link {href} matches no page")
            attrs["url"] = linked
        refs = {"navigation_area": ref("navigation_area", "platform-header")}
        if parent:
            refs["parent"] = ref("navigation_item", parent)
        items.append(record(key, attrs, {"en": {"title": node["title"]}}, refs, position=position))

    for index, node in enumerate(header.menu):
        entry(f"menu/{index}", node, index)
        for child_index, child in enumerate(node.get("children", [])):
            entry(f"menu/{index}-{child_index}", child, child_index, parent=f"menu/{index}")
    for index, group in enumerate(("explore", "involved", "legal")):
        gkey = f"footer/group-{group}"
        items.append(record(gkey, {"item_type": "dropdown", "visible": True, "privacy": "public"},
                            {"en": {"title": group.capitalize()}},
                            {"navigation_area": ref("navigation_area", "platform-footer")}, position=index))
        for pos, file in enumerate(site.footer.get(group, [])):
            refs = {"navigation_area": ref("navigation_area", "platform-footer"), "parent": ref("navigation_item", gkey)}
            attrs, texts = {"item_type": "link", "visible": True, "privacy": "public"}, None
            if site.pages[file].get("record_path"):
                attrs["url"] = f"/{prefix}/{site.path(file)}"
                texts = {"en": {"title": site.pages[file]["name"]}}
            else:
                refs["linkable"] = ref("page", page_key(site, file))
            items.append(record(f"footer/{page_key(site, file)}", attrs, texts, refs, position=pos))
    for file, page in site.pages.items():
        if not page.get("subnav"):
            continue
        area = f"section-{page_key(site, file)}"
        areas.append(record(area, {"visible": True}, {"en": {"name": page["name"]}}))
        members = [file] + [f for f, p in site.pages.items() if p.get("parent") == file
                            and not p.get("subnav_hidden") and not p.get("generated")]
        for pos, member in enumerate(members):
            items.append(record(f"{area}/{page_key(site, member)}",
                                {"item_type": "link", "visible": True, "privacy": "public"},
                                {"en": {"title": site.pages[member]["name"]}},
                                {"navigation_area": ref("navigation_area", area),
                                 "linkable": ref("page", page_key(site, member))}, position=pos))
    if site.footer.get("tagline"):
        gaps.add(2, "footer-tagline", "Footer tagline has no host model or slot; not carried (host app footer partial)")
    return areas, items


STATUS = {"held": "confirmed", "cancelled": "cancelled", "not_held": "not_held"}
ZONE = ZoneInfo("America/St_Johns")


def event_dates(foray):
    """Whole-day forays run to the end of the last day; a year with no confirmed dates is dated to the year."""
    if foray.get("start"):
        precision, first = "day", as_date(foray["start"])
        last = as_date(foray["end"]) if foray.get("end") else first
    else:
        precision = "year"
        first, last = dt.date(foray["year"], 1, 1), dt.date(foray["year"], 12, 31)
    return {"date_precision": precision,
            "starts_at": dt.datetime.combine(first, dt.time(0, 0), ZONE).isoformat(),
            "ends_at": dt.datetime.combine(last, dt.time(23, 59, 59), ZONE).isoformat()}


def as_date(value):
    return value if isinstance(value, dt.date) else dt.date.fromisoformat(str(value))


def event_description(foray):
    """What the site's card says under the dates: a status worth reading, the blurb and the report."""
    lines = []
    if foray.get("status") == "cancelled":
        lines.append("In-person foray cancelled.")
    if foray.get("blurb"):
        lines.append(foray["blurb"])
    return " ".join(lines)


FORAY_CARD_LINKS = re.compile(r'<li class="foray-card" id="foray-(\d{4})">.*?</li>', re.S)


def foray_links(site, rewrite):
    """Year -> the links under that year's card on the Past Forays page (its report, mostly), rewritten for CE."""
    path = os.path.join(site.root, "past_forays.html")
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as handle:
        cards = FORAY_CARD_LINKS.finditer(handle.read())
    found = {}
    for card in cards:
        links = re.search(r'<p class="foray-links">(.*?)</p>', card.group(0), re.S)
        if links:
            found[int(card.group(1))] = rewrite(links.group(1).strip(), "past_forays.html")
    return found


def build_events(site, uploads_by_path, gaps, blobs, rewrite=None):
    recs, seen = [], {}
    links = foray_links(site, rewrite or (lambda text, _page: text))
    for foray in site.forays:
        seen[foray["year"]] = seen.get(foray["year"], 0) + 1
        key = f"foray-{foray['year']}" + (f"-{seen[foray['year']]}" if seen[foray["year"]] > 1 else "")
        attrs = {"privacy": "public", "status": STATUS.get(foray.get("status", "held"), "draft"),
                 "timezone": "America/St_Johns", **event_dates(foray)}
        where = ", ".join(x for x in (foray.get("venue"), foray.get("area")) if x)
        if where:
            attrs["place_name"] = where
        tr = {"name": foray["name"]}
        description = event_description(foray)
        # A year with two forays has one report link, on the first.
        if seen[foray["year"]] == 1 and foray["year"] in links:
            words = f"<div>{html.escape(description, quote=False)}</div>" if description else ""
            description = f"{words}<div>{links[foray['year']]}</div>"
        if description:
            tr["description"] = description
        refs = {}
        if foray.get("page") in site.pages:
            refs["main_page"] = ref("page", page_key(site, foray["page"]))
        files = []
        art = (foray.get("art") or {}).get("file")
        card = f"images/forays/{foray['year']}.jpg"
        art = card if card in uploads_by_path else art
        up = uploads_by_path.get(art) if art else None
        if not up:
            up = uploads_by_path.get("images/forays/default.jpg")
        if up:
            files.append(file_entry(up, "cover_image"))
            register_blob(blobs, up, site.meta["organization"]["legal_name"])
        elif art:
            gaps.add(4, "event-card_art-unresolved", f"card_art {art} is not an inventoried upload (missing file)")
        recs.append(record(key, attrs, {"en": tr}, refs or None, files=files or None))
    return recs


def build_misc(site, uploads_by_path, gaps, blobs):
    org = site.meta["organization"]
    files = []
    logo = uploads_by_path.get(org.get("logo"))
    if logo:
        files.append(file_entry(logo, "logo"))
        register_blob(blobs, logo, org["legal_name"])
    community = record(COMMUNITY_KEY, {"privacy": "public"},
                       {"en": {"name": site.meta["name"], "description": site.pages[site.home]["description"]}},
                       files=files or None)
    contact = record("main", {}, refs={"contactable": ref("community", COMMUNITY_KEY)})
    gaps.add(2, "organization-fields", "Legal name, email, telephone and locality have no registered seed types "
             "(EmailAddress, PhoneNumber, Address) or fields; not carried")
    socials = []
    for pos, account in enumerate(site.socials):
        socials.append(record(account["platform"].lower(),
                              {"platform_name": account["platform"], "handle": account["handle"],
                               "url": account["url"], "privacy": "public"},
                              refs={"contact_detail": ref("contact_detail", "main")}))
        if account["platform"].lower() == "flickr":
            gaps.add(2, "social-flickr", "SocialMediaAccount::PLATFORMS has no Flickr")
    gaps.add(2, "social-icon", "SocialMediaAccount has no icon field; the icon follows the platform", len(socials))
    return community, contact, socials


def source_commit(root):
    try:
        out = subprocess.run(["git", "-C", root, "log", "-1", "--format=%H %cI"], capture_output=True, check=True)
        sha, stamp = out.stdout.decode().split()
        return sha, stamp
    except (subprocess.CalledProcessError, FileNotFoundError, ValueError):
        return None, "1970-01-01T00:00:00Z"


def build(site, uploads, prefix="en", upload_template=redirectlib.DEFAULT_UPLOAD_TEMPLATE):
    """Return ({'records/x.yml': (type, [records])}, blobs, gaps)."""
    gaps = Gaps()
    by_path = {u["path"]: u for u in uploads if u["status"] == "ok"}
    blobs = {}
    upload_recs = build_uploads(site, uploads, gaps, blobs)
    rewrite, link_report = linklib.make_rewriter(site, uploads, prefix, upload_template)
    pages, blocks, page_blocks = build_pages(site, uploads, gaps, blobs, rewrite)
    add_inline_uploads(blocks, uploads, upload_recs, blobs, site.meta["organization"]["legal_name"])
    gaps.add(4, "links-rewritten", "Relative page and file links were rewritten to CE paths at build time",
             len(link_report.rewritten))
    if link_report.unresolved:
        gaps.add(4, "links-unresolved", "Relative links that match no page or upload; left as written for the "
                 "interactive link walk: " + ", ".join(sorted({u for _p, u in link_report.unresolved})[:8]) + " ...",
                 len(link_report.unresolved))
    areas, items = build_navigation(site, gaps, rewrite, prefix)
    events = build_events(site, by_path, gaps, blobs, rewrite)
    persons, by_name, unlisted = peoplelib.build(site, record, gaps)
    publication_files, authorships = publicationlib.build(
        site, record, ref, by_path, (by_name, unlisted), COMMUNITY_KEY, source_commit(site.root)[1], gaps, blobs,
        file_entry, register_blob, rewrite=rewrite)
    community, contact, socials = build_misc(site, by_path, gaps, blobs)
    reds = redirectlib.records(redirectlib.build(site, uploads, prefix, upload_template))
    prefix_rules = [e for e in redirectlib.build(site, uploads, prefix, upload_template) if e["from"].endswith("/*")]
    if prefix_rules:
        gaps.add(2, "redirect-prefix-rules", "Redirect matches exact paths only; wildcard rules are not carried",
                 len(prefix_rules))
    gaps.add(2, "redirect-gone", "Redirect supports 410 but no deliberate-404 rule type; forced 404 paths are dropped")
    gaps.add(2, "redirect-upload-url", f"Upload redirect target assumes the planned short path {upload_template} "
             "(work item B1); today it is /:locale/f/:id/download")
    gaps.add(2, "layout-one-type-per-file", "The plan listed records/{uploads,pages,navigation,...}.yml; the C1 spec "
             "allows one type per file, so content blocks and nav items have their own files")
    gaps.add(5, "provenance", "Stable natural keys are emitted; fingerprint and provenance columns belong to the planter (C7)")
    gaps.add(6, "platform-target", "Packet carries no target; the caller supplies PLATFORM= (spec). Seed is still "
             "global on (type, identifier) until C7")
    gaps.add(10, "no-unplant", "No tombstone or unplant model; reruns can only add or upsert")
    gaps.add(12, "locale-en-only", "All content is en; the packet declares default_locale en and locales [en]")
    gaps.add(16, "packet-source", "Packets outside config/seeds need BETTER_TOGETHER_SEED_PACKET_ROOTS (resolved by "
             "Seeds::PacketSources, not a blocker)")
    files = {"records/uploads.yml": ("upload", upload_recs), "records/communities.yml": ("community", [community]),
             "records/contact_details.yml": ("contact_detail", [contact]),
             "records/social_media_accounts.yml": ("social_media_account", socials),
             "records/pages.yml": ("page", pages), "records/content_blocks.yml": ("content_block", blocks),
             "records/page_blocks.yml": ("page_block", page_blocks),
             "records/navigation_areas.yml": ("navigation_area", areas),
             "records/navigation_items.yml": ("navigation_item", items), "records/events.yml": ("event", events),
             "records/redirects.yml": ("redirect", reds)}
    files.update(publication_files)
    if persons:
        files["records/people.yml"] = ("person", persons)
    if authorships:
        files["records/authorships.yml"] = ("authorship", authorships)
    gaps.add(4, "cross-record-refs", "References use the type:key string form resolved packet-local; counted here",
             sum(len(r.get("refs", {})) for _t, recs in files.values() for r in recs))
    return files, blobs, gaps


def envelope(site, files, root):
    sha, stamp = source_commit(root)
    notes = f"Generated by scripts/ce/seed_packet.py from {sha}" if sha else "Generated by scripts/ce/seed_packet.py"
    return {"better_together": {"version": "2.0", "seed": {
        "type": "BetterTogether::Seed", "identifier": PACKET_ID, "created_by": "foray-ce seed_packet.py",
        "created_at": stamp, "description": f"Content of {site.meta['url']} as a seed packet",
        "origin": {"platforms": [], "contributors": [site.meta["organization"]["legal_name"]], "usage_notes": notes}},
        "seed_pack": {"schema_version": "1.0", "pack_type": "content", "install_tier": "optional",
                      "marketing_name": site.meta["name"], "selectable_in_setup_wizard": False, "dependencies": []},
        "packet": {"id": PACKET_ID, "version": "1.0.0", "mode": "add_only", "default_locale": "en", "locales": ["en"],
                   "unsupported_locale_policy": "skip", "records": sorted(files), "manifest": "MANIFEST.json"}}}


def manifest(site, files_text, blobs, stamp):
    owner = site.meta["organization"]["legal_name"]
    entries = []
    for rel, text in sorted(files_text.items()):
        data = text.encode("utf-8")
        entries.append({"path": rel, "sha256": hashlib.sha256(data).hexdigest(), "size": len(data),
                        "media_type": "application/yaml", "owner": owner})
    for sha, info in sorted(blobs.items()):
        entries.append({"path": f"blobs/{sha}", "sha256": sha, "size": info["size"], "media_type": info["media_type"],
                        "owner": info["owner"]})
    return {"schema": "2.0", "algorithm": "sha256", "packet_id": PACKET_ID, "generated_at": stamp, "files": entries}


def dump(data):
    return yaml.safe_dump(data, sort_keys=False, allow_unicode=True, width=120)


def render(site, files, blobs, root):
    text = {rel: dump({"version": "2.0", "type": rtype, "records": recs}) for rel, (rtype, recs) in files.items()}
    text["packet.yml"] = dump(envelope(site, files, root))
    stamp = source_commit(root)[1]
    man = manifest(site, text, blobs, stamp)
    text["MANIFEST.json"] = json.dumps(man, indent=2, ensure_ascii=False) + "\n"
    return text, man


def link_blob(src, dst, mode):
    if os.path.exists(dst):
        return
    if mode == "symlink":
        os.symlink(os.path.abspath(src), dst)
    elif mode == "hardlink":
        try:
            os.link(src, dst)
        except OSError:
            shutil.copyfile(src, dst)
    elif mode == "copy":
        shutil.copyfile(src, dst)


def write(out, text, blobs, root, blob_mode):
    os.makedirs(os.path.join(out, "records"), exist_ok=True)
    for rel, body in text.items():
        with open(os.path.join(out, rel), "w", encoding="utf-8") as handle:
            handle.write(body)
    if blob_mode == "none":
        return
    os.makedirs(os.path.join(out, "blobs"), exist_ok=True)
    for sha, info in blobs.items():
        link_blob(os.path.join(root, info["source"]), os.path.join(out, "blobs", sha), blob_mode)
