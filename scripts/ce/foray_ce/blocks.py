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
EMPTY_LIST = re.compile(r"<(ul|ol|li|p|div|span|section|figure)\b[^>]*>\s*</\1>", re.I)
COMMENT = re.compile(r"<!--.*?-->", re.S)
CARD = re.compile(r'<li\b[^>]*class="[^"]*\bcard\b[^"]*"[^>]*>.*?</li>', re.S | re.I)
SENTINEL = re.compile(r"^BLOCK:(\d+)$")
KEEP_WITHOUT_TEXT = re.compile(r"<(hr|table|iframe|video|audio)\b", re.I)


def tidy(html):
    previous = None
    while previous != html:
        previous = html
        html = EMPTY_LIST.sub("", EMPTY_LINK.sub("", COMMENT.sub("", html)))
    return html


class Image:
    """One lifted image: its source path, alt text, and the link it sat inside (if any)."""

    def __init__(self, src, alt, href):
        self.src, self.alt, self.href = src, alt, href


class Card:
    """A card (cover image, label, optional title, text and one link) lifted whole out of a list of cards."""

    def __init__(self, image, href, label, text, **shown):
        self.image, self.href, self.label, self.text = image, href, label, text
        # The card's own words and picture size, for a card that stays as text on the page.
        self.title, self.link_text = shown.get("title", ""), shown.get("link_text", "")
        self.body, self.size = shown.get("body", ""), shown.get("size", (None, None))


class _CardReader(HTMLParser):
    """Reads one card: its first image, first link, title (h2-h4), label (.issue-label) and paragraph text."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.img = self.href = None
        self.hidden = 0
        self.texts = {"label": [], "title": [], "text": [], "link": []}
        self.into = []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        classes = (a.get("class") or "").split()
        if tag == "img" and self.img is None:
            self.img = a
        if tag == "a":
            self.href = self.href or a.get("href")
            if "media-card-link" not in "".join(self.into):
                pass
        if "visually-hidden" in classes:
            self.hidden += 1
        self.into.append("|".join(classes + [tag]))

    def handle_endtag(self, tag):
        if self.into:
            popped = self.into.pop()
            if "visually-hidden" in popped.split("|"):
                self.hidden -= 1

    def handle_data(self, data):
        if self.hidden or not data.strip():
            return
        context = "|".join(self.into)
        if "issue-label" in context:
            key = "label"
        elif re.search(r"(^|\|)h[2-4]\b", context):
            key = "title"
        elif "media-card-link" in context:
            key = "link"
        elif "|p" in "|" + context or context.endswith("p"):
            key = "text"
        else:
            return
        self.texts[key].append(data.strip())


def read_card(markup, resolve):
    reader = _CardReader()
    reader.feed(markup)
    reader.close()
    if not reader.img:
        return None
    # A cover thumbnail already points at its upload; such a card is lifted only when it links to a page.
    src = reader.img.get("src") or ""
    linked_page = bool(reader.href) and not reader.href.startswith("/f/")
    if not resolve(src) and not (src.startswith("/f/") and linked_page):
        return None
    t = {k: " ".join(v) for k, v in reader.texts.items()}
    label = t["label"] or (f"{t['title']}: {t['link']}" if t["title"] and t["link"] else t["title"] or t["link"])
    image = Image(reader.img.get("src"), reader.img.get("alt") or "", None)
    return Card(image, reader.href, label, t["text"] if t["label"] == "" else "",
                title=t["title"] or t["label"], link_text=t["link"], body=t["text"],
                size=(reader.img.get("width"), reader.img.get("height")))


def lift_cards(html, resolve, lifted):
    """Replace every card <li> that holds a liftable image with a sentinel comment; keep the Card objects in order."""

    def sub(match):
        card = read_card(match.group(0), resolve)
        if card is None:
            return match.group(0)
        lifted.append(("card", card))
        return f"<!--BLOCK:{len(lifted) - 1}-->"

    return CARD.sub(sub, html)


def lift_containers(html, containers, lifted):
    """Replace <ul class="X">...</ul> with a sentinel for each class X in `containers` ({class: part})."""
    for name, part in containers.items():
        def sub(_m, part=part):
            lifted.append(part)
            return f"<!--BLOCK:{len(lifted) - 1}-->"

        html = re.sub(rf'<ul\b[^>]*class="[^"]*\b{re.escape(name)}\b[^"]*"[^>]*>.*?</ul>', sub, html, flags=re.S)
    return html


class _Splitter(HTMLParser):
    def __init__(self, resolve):
        super().__init__(convert_charrefs=False)
        self.resolve = resolve
        self.lifted = []
        self.parts, self.stack, self.buf = [], [], []

    def flush(self):
        reopen = "".join(raw for _tag, raw in self.stack)
        close = "".join(f"</{tag}>" for tag, _raw in reversed(self.stack))
        text = "".join(self.buf)
        # Closing the open ancestors can leave an emptied link or list behind; remove those before judging the part.
        whole = tidy(text + close)
        if TAGS.sub("", whole).strip() or KEEP_WITHOUT_TEXT.search(whole):
            self.parts.append(("html", whole))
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
        found = SENTINEL.match(data)
        if not found:
            return self.emit(f"<!--{data}-->")
        self.flush()
        self.parts.append(self.lifted[int(found.group(1))])

    def image(self, attrs, raw):
        src = attrs.get("src") or ""
        if not self.resolve(src):
            return self.emit(raw)
        anchor = next((r for t, r in reversed(self.stack) if t == "a"), None)
        found = re.search(r'href=["\']([^"\']*)["\']', anchor) if anchor else None
        self.flush()
        self.parts.append(("image", Image(src, attrs.get("alt") or "", found.group(1) if found else None)))


def split(html, resolve, containers=None, lifted=None):
    """Return [('html', str) | ('image', Image) | ('card', Card) | part from containers] in reading order.

    `resolve(src)` is truthy for liftable images. `containers` maps a list class to a part that replaces the whole
    list (the foray directory becomes an events block, for example)."""
    lifted = [] if lifted is None else lifted
    html = lift_containers(html, containers or {}, lifted)
    html = lift_cards(html, resolve, lifted)
    splitter = _Splitter(resolve)
    splitter.lifted = lifted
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
