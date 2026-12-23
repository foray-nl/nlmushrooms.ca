"""The static site's header: its menu tree and its banner with social links, read from the built home page."""
from html import escape
from html.parser import HTMLParser


class _Header(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.menu, self.social, self.banner = [], [], None
        self.in_header = self.in_menu = False
        self.dropdown = self.label = self.link = self.icon = None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        classes = (a.get("class") or "").split()
        if tag == "header" and self.banner is None:
            self.in_header = True
        elif self.in_header and tag == "img":
            self.banner = (a.get("src"), a.get("alt") or "")
        elif self.in_header and tag == "a" and "social-link" in classes:
            self.link = {"href": a.get("href"), "label": a.get("aria-label") or a.get("title") or "", "icon": ""}
            self.social.append(self.link)
        elif self.in_header and tag == "i" and self.link:
            self.link["icon"] = a.get("class") or ""
        elif tag == "ul" and "navbar-nav" in classes:
            self.in_menu = True
        elif self.in_menu and tag == "button" and "dropdown-toggle" in classes:
            self.dropdown = {"title": "", "children": []}
            self.menu.append(self.dropdown)
            self.label = self.dropdown
        elif self.in_menu and tag == "a":
            self.label = {"title": "", "href": a.get("href")}
            (self.dropdown["children"] if "dropdown-item" in classes else self.menu).append(self.label)

    def handle_endtag(self, tag):
        if tag == "header":
            self.in_header = False
        elif tag in ("a", "button"):
            self.label = self.link = None
        elif tag == "nav" and self.in_menu:
            self.in_menu = False

    def handle_data(self, data):
        if self.label is not None:
            self.label["title"] = " ".join((self.label["title"] + data).split())


def read(html):
    parser = _Header()
    parser.feed(html)
    parser.close()
    return parser


def header_slot(header, banner_url):
    """Markup for the CE platform's "above header" content slot: the banner and the social links."""
    links = "".join(
        f'<li><a class="social-link" href="{escape(s["href"])}" target="_blank" rel="noopener noreferrer" '
        f'title="{escape(s["label"])}" aria-label="{escape(s["label"])}">'
        f'<i class="{escape(s["icon"])}" aria-hidden="true"></i></a></li>' for s in header.social)
    return (f'<div class="site-banner"><img src="{escape(banner_url)}" alt="{escape(header.banner[1])}">'
            f'<div class="social-links"><ul>{links}</ul></div></div>\n')
