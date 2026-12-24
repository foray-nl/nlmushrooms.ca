"""The platform's look that a seed packet cannot carry: a stylesheet and the banner header's data.

    python3 scripts/ce/foray_ce/theme.py     rewrites scripts/ce/data/platform.css and header.json

The stylesheet is the content styles of assets/styles/site.css plus CE-specific layout. Header, navigation, breadcrumb and footer
belong to CE and take their colours from data/platform_theme.json. scripts/ce/apply_platform_look.rb applies all three.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SOURCE = ROOT / "assets/styles/site.css"
TARGET = ROOT / "scripts/ce/data/platform.css"
HEADER_TARGET = ROOT / "scripts/ce/data/header.json"
# What site.css does with <main> and element rules, restated for CE's page container.
PAGE_CSS = """/* Type, matching the site */
body, h1, h2, h3, h4, h5, h6, p, li, a, .nav-link { font-family: "Tahoma", Arial, sans-serif; letter-spacing: normal; }
h1, h2, h3, h4 { font-weight: 700; line-height: normal; }
:where(#page-container) p { line-height: normal; }
/* Menu: the site's weight and pill shape; the theme colours the current item */
header .navbar .navbar-nav .nav-link { font-weight: 600; border-radius: 4px; padding: 0.4em 0.8em; }
header .navbar .navbar-nav .nav-link::before, header .navbar .navbar-nav .nav-link:not(.dropdown-toggle)::after { content: none; }
/* The site highlights no menu on a foray year page (the ones with a poster) */
body:has(#page-container > .foray-poster) #main-nav .navbar .navbar-nav .nav-link.active:not([aria-current]):not(:hover):not(:focus-visible) { background: transparent; }
#page-container .trix-content li { margin: 0; }
/* Issue covers: a small picture with its text beside it */
.content-block.issue-cover img { max-width: 12rem; height: auto; }
@media (min-width: 768px) {
  #page-container > .content-block.issue-cover { float: left; margin: 0 1.5rem 1rem 0 !important; width: 12rem; }
  /* The issue tabs start below the floated cover, as on the old page. */
  #page-container > .page-block-tabs { clear: both; }
  /* What follows the reader starts below the cover, not beside it */
  #page-container > .content_pdf_reader_block ~ .content-block { clear: both; }
  #page-container > :not([class*="home-"]) .trix-content p:has(> img:only-child) { float: left; clear: both; margin-right: 1.5rem; }
  /* A floated picture stays inside its own block, so the next card starts below it */
  #page-container > :not([class*="home-"]) .trix-content:has(p > img:only-child) { display: flow-root; }
}
/* Text saved in the editor becomes plain divs: keep paragraph spacing */
#page-container .trix-content > div { margin-bottom: 1rem; }
/* Home page panels: one block each, placed as the site places them */
#page-container > [class*="home-"] { border-radius: 8px; padding: 1rem; margin: 0 !important; }
/* The orange panels keep black text in both colour modes; the picture panels follow the page. */
#page-container > [class*="home-"]:not(.home-foray, .home-photo) { background: #ffa64c; border: 1px solid #222; color: #000; --bs-body-color: #000; --bs-emphasis-color: #000; --bs-heading-color: #000; }
#page-container > [class*="home-"]:not(.home-foray, .home-photo) a { color: #1b2a6b; }
#page-container > [class*="home-"] img { max-width: 100%; height: auto; }
#page-container > .home-foray, #page-container > .home-photo { padding: 0; }
#page-container > :is(.home-about, .home-foray) { text-align: center; }
#page-container > .home-about .trix-content p:not(:has(img)) { text-align: justify; }
#page-container:has(> .home-about) { display: grid; grid-template-columns: 1fr; gap: 1.5rem; align-items: start; }
#page-container:has(> .home-about) > * { grid-column: 1 / -1; min-width: 0; width: 100%; }
@media (min-width: 900px) {
  #page-container:has(> .home-about) { grid-template-columns: repeat(3, 1fr); grid-template-areas: "about foray poster" "book book poster" "book book photo"; }
  #page-container > .home-about { grid-area: about; }
  #page-container > .home-foray { grid-area: foray; }
  #page-container > .home-poster-sale { grid-area: poster; }
  #page-container > .home-book { grid-area: book; }
  #page-container > .home-photo { grid-area: photo; }
}
/* The book cover sits to the right of the order details */
@media (min-width: 600px) {
  #page-container > .home-book .trix-content p:has(> img:only-child) { float: right; margin: 0 0 0.75rem 1rem; }
}
/* Foray cards: link-coloured, underlined year. CE's card title does not follow the theme link colour yet. */
.events-block-collection .card-title a { color: var(--bs-link-color) !important; text-decoration: underline !important; }
/* The host app's success colour is too light for white badge text, and themes have no success colour yet. */
.text-bg-success { color: #10261c !important; }
/* Foray year pages: poster beside the text */
.content-block.foray-poster img { width: 100%; max-width: 25rem; height: auto; border-radius: 10px; }
@media (min-width: 768px) {
  #page-container:has(> .foray-poster) { display: grid; grid-template-columns: minmax(0, 25rem) minmax(0, 1fr); column-gap: 2rem; align-items: start; }
  #page-container:has(> .foray-poster) > * { grid-column: 1 / -1; min-width: 0; }
  #page-container:has(> .foray-poster) > .foray-poster { grid-column: 1; width: 100%; margin: 0; }
  #page-container:has(> .foray-poster) > .foray-poster + .content-block { grid-column: 2; width: 100%; margin: 0 !important; }
}
"""
# The leading words of the comment that opens each section to keep, in site.css.
SECTIONS = ("Utilities", "Home page:", "Single-column text", "Past Forays", "Media card", "science.html",
            "Resources pages", "Omphalina: issue cover", "max-height is the frame", "Species list", "Flickr image",
            "Omphalina contributors", "Tabs, page pictures", "The issue's contributors", "Link icons")
COMMENT = re.compile(r"^/\*\s*(.*)", re.M)
# The new-tab and external-link icons apply to page content only, not to CE's own menus and buttons.
ICON_LINK = re.compile(r'(?<![\w.:-])a(?=\[target="_blank"\]:where|\[href\^="http"\]:where|\[data-reader-page\])')


def sections(css):
    """(comment text, section text) pairs; a section runs from its comment to the next one at the start of a line."""
    starts = list(COMMENT.finditer(css))
    ends = [m.start() for m in starts[1:]] + [len(css)]
    return [(m.group(1), css[m.start():end].rstrip()) for m, end in zip(starts, ends)]


# site.css is light only. Its fixed colours become the variables the theme sets, which follow the colour mode.
MODE_COLOURS = ((r"(background(?:-color)?:\s*)#fff(?:fff)?\b", "var(--bs-body-bg)"),
                (r"(background(?:-color)?:\s*)#f5f5f5\b", "var(--bs-tertiary-bg)"),
                (r"(border(?:-top|-bottom|-left|-right)?:\s*[^;{}]*?)#d9d9d9\b", "var(--bs-border-color)"),
                (r"(?<![-\w])(color:\s*)#243542\b", "var(--bs-emphasis-color)"),
                (r"(?<![-\w])(color:\s*)#4a5a66\b", "var(--bs-secondary-color)"),
                (r"(?<![-\w])(color:\s*)#b8480f\b", "var(--bs-link-color)"))


def follow_colour_mode(css):
    """Swap fixed light colours for theme variables; a rule that sets its own fill keeps its own text colour."""
    def swap(rule):
        body = rule.group(0)
        if re.search(r"background(?:-color)?:\s*#(?:243542|ffa64c)", body):
            return body
        for pattern, variable in MODE_COLOURS:
            body = re.sub(pattern, lambda m, variable=variable: m.group(1) + variable, body)
        return body

    return re.sub(r"\{[^{}]*\}", swap, css)


def build(css):
    found = sections(css)
    missing = [name for name in SECTIONS if not any(title.startswith(name) for title, _ in found)]
    if missing:
        raise ValueError(f"site.css sections not found: {', '.join(missing)}")
    kept = "\n".join(text for title, text in found if title.startswith(SECTIONS))
    kept = kept.replace("main.page a.", "main a.")
    header = "/* Generated by scripts/ce/foray_ce/theme.py from assets/styles/site.css. Do not edit by hand. */\n"
    return header + ICON_LINK.sub("main a", follow_colour_mode(kept)) + "\n" + PAGE_CSS


def build_header(root):
    """The banner upload and social links that the platform's banner header shows."""
    sys.path.insert(0, str(root / "scripts/ce"))
    from foray_ce import blocks, chrome, inventory, site

    foray = site.Site(str(root))
    header = chrome.read((root / foray.home).read_text(encoding="utf-8"))
    banner = blocks.resolver(inventory.build(foray, hash_files=False))(header.banner[0])
    if not banner:
        raise ValueError(f"banner {header.banner[0]} is not an available file")
    return chrome.header_data(header, banner["slug"])


if __name__ == "__main__":
    TARGET.write_text(build(SOURCE.read_text(encoding="utf-8")), encoding="utf-8")
    HEADER_TARGET.write_text(json.dumps(build_header(ROOT), indent=2) + "\n", encoding="utf-8")
