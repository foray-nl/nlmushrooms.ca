"""Splits a page body into content-block parts so images become Image blocks instead of inline <img> markup.

An end user can swap a picture, edit its alt text or reorder images only when each one is its own block. The
splitter walks the body once, lifts every <img> that resolves to a known upload out of the markup and keeps the rest
as HTML parts. Open ancestors are closed before the lifted image and reopened after it, so each HTML part stays
balanced and keeps the classes of its wrappers. Parts with no text left (an emptied link, an empty wrapper) are
dropped. Reusable for any static-site migration: it needs only a resolver from an image src to an upload.
"""
import re
from html.parser import HTMLParser

from . import links as linklib

VOID = {"br", "hr", "img", "input", "meta", "link", "source", "wbr", "area", "col", "base", "embed", "param", "track"}
TAGS = re.compile(r"<[^>]+>")
EMPTY_LINK = re.compile(r"<a\b[^>]*>\s*</a>", re.I)
KEEP_WITHOUT_TEXT = re.compile(r"<(hr|table|iframe|video|audio)\b", re.I)


class Image:
    """One lifted image: its source path, alt text, and the link it sat inside (if any)."""

    def __init__(self, src, alt, href):
        self.src, self.alt, self.href = src, alt, href


class _Splitter(HTMLParser):
    def __init__(self, resolve):
        super().__init__(convert_charrefs=False)
        self.resolve = resolve
        self.parts, self.stack, self.buf = [], [], []

    def flush(self):
        text = EMPTY_LINK.sub("", "".join(self.buf))
        reopen = "".join(raw for _tag, raw in self.stack)
        close = "".join(f"</{tag}>" for tag, _raw in reversed(self.stack))
        if TAGS.sub("", text).strip() or KEEP_WITHOUT_TEXT.search(text):
            self.parts.append(("html", text + close))
        self.buf = [reopen]

    def emit(self, text):
        self.buf.append(text)

    def handle_starttag(self, tag, attrs):
        raw = self.get_starttag_text()
        if tag == "img":
            return self.image(dict(attrs), raw)
        self.emit(raw)
        if tag not in VOID:
            self.stack.append((tag, raw))

    def handle_startendtag(self, tag, attrs):
        raw = self.get_starttag_text()
        if tag == "img":
            return self.image(dict(attrs), raw)
        self.emit(raw)

    def handle_endtag(self, tag):
        self.emit(f"</{tag}>")
        for index in range(len(self.stack) - 1, -1, -1):
            if self.stack[index][0] == tag:
                del self.stack[index:]
                break

    def handle_data(self, data):
        self.emit(data)

    def handle_entityref(self, name):
        self.emit(f"&{name};")

    def handle_charref(self, name):
        self.emit(f"&#{name};")

    def handle_comment(self, data):
        self.emit(f"<!--{data}-->")

    def image(self, attrs, raw):
        src = attrs.get("src") or ""
        if not self.resolve(src):
            return self.emit(raw)
        anchor = next((r for t, r in reversed(self.stack) if t == "a"), None)
        found = re.search(r'href=["\']([^"\']*)["\']', anchor) if anchor else None
        self.flush()
        self.parts.append(("image", Image(src, attrs.get("alt") or "", found.group(1) if found else None)))


def split(html, resolve):
    """Return [('html', str) | ('image', Image)] in reading order. `resolve(src)` is truthy for liftable images."""
    splitter = _Splitter(resolve)
    splitter.feed(html)
    splitter.close()
    splitter.flush()
    return splitter.parts


def resolver(uploads):
    """src -> upload dict for an image path relative to the legacy root, else None."""
    by_path = {"/" + u["path"]: u for u in uploads if u["status"] == "ok"}

    def resolve(src):
        legacy = linklib.legacy_path(src)
        return by_path.get(legacy) if legacy else None

    return resolve
