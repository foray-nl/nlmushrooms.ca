"""Rewrites page fragments into what the CE rich text editor keeps, so a steward can edit them without losing anything.

The editor keeps headings, paragraphs, lists, quotes, links, bold, italic and line breaks. Tables, forms and embeds
cannot be expressed, so a fragment holding one is left as Html. Reusable for any static-site migration.
"""
from html import escape
from html.parser import HTMLParser

from .blocks import VOID

KEEP_AS_HTML = ("<table", "<form", "<iframe", "<video", "<audio")
HEADINGS = {"h1", "h2", "h3", "h4", "h5", "h6"}
BLOCKS = HEADINGS | {"p", "ul", "ol", "blockquote", "address", "dl", "div", "section", "article", "figure", "nav"}
# Wrapper classes worth carrying onto a picture's block, so the stylesheet can still size it.
LAYOUT_CLASSES = {"issue-cover"}
SKIP_CLASSES = {"visually-hidden"}


class _Tree(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = {"tag": "", "attrs": {}, "kids": []}
        self.stack = [self.root]

    def handle_starttag(self, tag, attrs):
        node = {"tag": tag, "attrs": dict(attrs), "kids": []}
        self.stack[-1]["kids"].append(node)
        if tag not in VOID:
            self.stack.append(node)

    def handle_endtag(self, tag):
        for index in range(len(self.stack) - 1, 0, -1):
            if self.stack[index]["tag"] == tag:
                del self.stack[index:]
                return

    def handle_data(self, data):
        self.stack[-1]["kids"].append(data)


def _classes(node):
    return set((node["attrs"].get("class") or "").split())


def _skipped(node):
    return bool(_classes(node) & SKIP_CLASSES) or (node["tag"] == "i" and not node["kids"])


def _thumbnail(node, limit=150, alt=""):
    """A picture that stays inside the text; the editor keeps its size, so it is scaled here."""
    attrs = node["attrs"]
    size = ""
    width, height = attrs.get("width"), attrs.get("height")
    if width and height and width.isdigit() and height.isdigit():
        shown = min(int(width), limit)
        size = f' width="{shown}" height="{round(int(height) * shown / int(width))}"'
    return f'<img src="{escape(attrs.get("src") or "")}" alt="{escape(alt)}"{size}>'


def _has_block(node):
    return any(not isinstance(k, str) and (k["tag"] in HEADINGS | {"p", "address", "dl", "img"} or
               (k["tag"] not in ("ul", "ol") and _has_block(k))) for k in node["kids"])


class _Writer:
    def __init__(self, keep_pictures=False):
        self.keep_pictures = keep_pictures
        self.segments, self.html, self.run, self.classes = [], [], [], []

    def picture(self, node):
        return _thumbnail(node, 326 if self.keep_pictures else 150, node["attrs"].get("alt") or "")

    def inline(self, node, in_list=False):
        if isinstance(node, str):
            return escape(node, quote=False)
        if _skipped(node):
            return ""
        tag = node["tag"]
        if tag == "br":
            return "<br>"
        if tag == "img":
            return self.picture(node)
        inner = "".join(self.inline(k, in_list) for k in node["kids"])
        if tag == "a":
            href = node["attrs"].get("href") or ""
            # Page anchors do not survive the editor, except the letter headings CE anchors itself; a PDF page
            # number on a file link does.
            if href.startswith("/en/") and "#letter-" not in href:
                href = href.split("#")[0]
            href = href.replace("#letter-", "#section-")
            return f'<a href="{escape(href)}">{inner.strip()}</a>' if href and inner.strip() else inner
        if tag in ("strong", "b"):
            return f"<strong>{inner}</strong>"
        if tag in ("em", "i"):
            return f"<em>{inner}</em>"
        if tag in ("ul", "ol"):
            return self.list_(node)
        if tag in ("div", "span", "p") and in_list:
            return inner + " "
        return inner

    def list_(self, node):
        items = [self.inline_text(k, in_list=True) for k in node["kids"]
                 if not isinstance(k, str) and k["tag"] == "li" and not _skipped(k)]
        body = "".join(f"<li>{item}</li>" for item in items if item)
        return f"<{node['tag']}>{body}</{node['tag']}>" if body else ""

    def inline_text(self, node, in_list=False):
        return " ".join("".join(self.inline(k, in_list) for k in node["kids"]).split())

    def flush_run(self):
        text = " ".join("".join(self.run).split())
        self.run = []
        text = text.removesuffix("<br>")
        if text.replace("<br>", "").strip():
            self.html.append(f"<p>{text}</p>")

    def flush(self):
        self.flush_run()
        if self.html:
            self.segments.append(("text", "".join(self.html), sorted(set(self.classes))))
        self.html, self.classes = [], []

    def block(self, markup):
        self.flush_run()
        if markup:
            self.html.append(markup)

    def walk(self, node):
        """A layout class belongs to its own wrapper only, so that wrapper gets segments of its own."""
        if not isinstance(node, str) and _classes(node) & LAYOUT_CLASSES and not _skipped(node):
            self.flush()
            self._walk(node)
            self.flush()
        else:
            self._walk(node)

    def _walk(self, node):
        if isinstance(node, str):
            self.run.append(escape(node, quote=False))
            return
        if _skipped(node):
            return
        tag, names = node["tag"], _classes(node)
        self.classes.extend(names & LAYOUT_CLASSES)
        linked = [k for k in node["kids"] if tag == "a" and not isinstance(k, str) and k["tag"] == "img"]
        if linked and (self.keep_pictures or not linked[0]["attrs"].get("alt")):
            self.run.append(self.inline(node) + "<br>")
            return
        if tag == "img":
            alt, src = node["attrs"].get("alt") or "", node["attrs"].get("src") or ""
            if self.keep_pictures or not alt:
                self.run.append(self.picture(node) + "<br>")
                return
            keep = sorted(set(self.classes))
            self.flush()
            self.segments.append(("image", src, alt, keep))
        elif tag in HEADINGS:
            text = self.inline_text(node)
            self.block(f"<{tag}>{text}</{tag}>" if text else "")
        elif tag in ("p", "address") and not any(not isinstance(k, str) and k["tag"] == "img" for k in node["kids"]):
            text = self.inline_text(node)
            self.block(f"<p>{text}</p>" if text else "")
        elif tag == "dl":
            pairs, term = [], ""
            for kid in (k for k in node["kids"] if not isinstance(k, str)):
                if kid["tag"] == "dt":
                    term = self.inline_text(kid)
                elif kid["tag"] == "dd":
                    pairs.append(f"<strong>{term}:</strong> {self.inline_text(kid)}")
            self.block(f"<p>{'<br>'.join(pairs)}</p>" if pairs else "")
        elif tag in ("ul", "ol"):
            if _has_block(node):
                for kid in node["kids"]:
                    if not isinstance(kid, str):
                        self.walk(kid)
            else:
                self.block(self.list_(node))
        elif tag == "blockquote":
            self.block(f"<blockquote>{self.inline_text(node)}</blockquote>")
        elif tag in BLOCKS or tag in ("li", "") or any(not isinstance(k, str) and k["tag"] in BLOCKS | {"img"}
                                                        for k in node["kids"]):
            self.flush_run()
            for kid in node["kids"]:
                self.walk(kid)
            self.flush_run()
        else:
            self.run.append(self.inline(node))


def convert(fragment, keep_pictures=False):
    """Return segments or None when the fragment must stay Html.

    A segment is ("text", html, classes) or ("image", src, alt, classes)."""
    if any(mark in fragment.lower() for mark in KEEP_AS_HTML):
        return None
    tree = _Tree()
    tree.feed(fragment)
    tree.close()
    writer = _Writer(keep_pictures)
    writer.walk(tree.root)
    writer.flush()
    return writer.segments
