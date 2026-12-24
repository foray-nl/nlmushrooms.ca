"""The platform's look that a seed packet cannot carry: a stylesheet and the banner above the CE header.

    python3 scripts/ce/foray_ce/theme.py     rewrites scripts/ce/data/platform.css and header_slot.html

The stylesheet is the content styles of assets/styles/site.css plus the banner's. Navigation, breadcrumb and footer
belong to CE and take their colours from data/platform_theme.json. scripts/ce/apply_platform_look.rb applies all three.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SOURCE = ROOT / "assets/styles/site.css"
TARGET = ROOT / "scripts/ce/data/platform.css"
SLOT_TARGET = ROOT / "scripts/ce/data/header_slot.html"
# Not copied from site.css: its rules target every <header>, which would restyle CE's own.
BANNER_CSS = """/* Banner and social links above the CE header */
.site-banner { position: relative; text-align: center; padding: 1.5rem 1rem 1rem; background: #f5f5f5; }
.site-banner img { max-width: 100%; height: auto; border-radius: 8px; }
.site-banner .social-links ul { display: flex; justify-content: center; gap: 0.6rem; list-style: none; margin: 0.75rem 0 0; padding: 0; }
.site-banner .social-link { display: inline-flex; align-items: center; justify-content: center; width: 44px; height: 44px; border-radius: 50%; background: #243542; color: #fff; font-size: 1.3rem; text-decoration: none; }
.site-banner .social-link:hover, .site-banner .social-link:focus-visible { background: #ee722a; color: #fff; }
.site-banner .social-link:focus-visible { outline: 3px solid #243542; outline-offset: 2px; }
@media (min-width: 1240px) {
  .site-banner .social-links { position: absolute; top: 1.5rem; right: 1.5rem; }
  .site-banner .social-links ul { margin: 0; flex-direction: column; }
}
"""
# What site.css does with <main> and element rules, restated for CE's page container.
PAGE_CSS = """/* Type, matching the site */
body, h1, h2, h3, h4, h5, h6, p, li, a, .nav-link { font-family: "Tahoma", Arial, sans-serif; letter-spacing: normal; }
h1, h2, h3, h4 { font-weight: 700; line-height: normal; }
:where(#page-container) h1 { font-size: 2rem; }
:where(#page-container) h2 { font-size: 1.5rem; }
:where(#page-container) h3 { font-size: 1.17rem; }
:where(#page-container) p { line-height: normal; }
:where(#page-container) :is(p, li) { color: #222; }
/* Menu: the site marks the current page, and the menu holding it, with an orange pill */
header .navbar .navbar-nav .nav-link { font-weight: 600; border-radius: 4px; padding: 0.4em 0.8em; }
header .navbar .navbar-nav .nav-link.active { border-bottom-color: transparent; }
header .navbar .navbar-nav .nav-link::before, header .navbar .navbar-nav .nav-link:not(.dropdown-toggle)::after { content: none; }
header .navbar .navbar-nav .nav-link:hover, header .navbar .navbar-nav .nav-link:focus-visible, header .navbar .navbar-nav .nav-link[aria-current="page"], header .navbar .navbar-nav .nav-link.active { background: #b8480f; color: #fff; text-decoration: none; border-bottom-color: transparent; }
header .navbar .dropdown-item[aria-current="page"] { background: #b8480f; color: #fff; }
/* The site highlights no menu on a foray year page (the ones with a poster) */
body:has(#page-container > .foray-poster) header .navbar .navbar-nav .nav-link.active:not([aria-current]):not(:hover):not(:focus-visible) { background: transparent; }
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
#page-container > [class*="home-"] { background: #ffa64c; color: #000; border: 1px solid #222; border-radius: 8px; padding: 1rem; margin: 0 !important; }
#page-container > [class*="home-"] a { color: #1b2a6b; }
#page-container > [class*="home-"] img { max-width: 100%; height: auto; }
#page-container > .home-foray, #page-container > .home-photo { background: none; border: 0; padding: 0; }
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
/* The banner already names the organisation: keep the account row slim, the name stays for screen readers */
header #top-nav { justify-content: flex-end !important; padding-bottom: 0; }
header #top-nav .navbar-brand { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
/* Past forays cards: the whole poster, the year, the place and the dates, as on the site */
.events-block-collection .card-img-top { object-fit: contain !important; height: auto !important; width: 100% !important; max-height: none !important; max-width: none !important; }
.events-block-collection .card-title a { color: #b8480f !important; text-decoration: underline !important; }
.events-block-collection :is(.event-hosts, .card-title ~ .badge, .event-datetime .badge) { display: none !important; }
/* Section menu: a row above the page, not a side column */
.row:has(> #sidebar_nav) > div { width: 100%; }
.row > #sidebar_nav { order: -1; }
#sidebar_nav .accordion { display: flex; flex-wrap: wrap; justify-content: center; gap: 0.25rem; margin-bottom: 1rem; }
#sidebar_nav .accordion > * { border: 0; background: none; }
#sidebar_nav a { color: #243542; }
#sidebar_nav a[aria-current="page"], #sidebar_nav a.active { color: #243542; font-weight: 700; text-decoration: underline; text-underline-offset: 0.4em; }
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


def build(css):
    found = sections(css)
    missing = [name for name in SECTIONS if not any(title.startswith(name) for title, _ in found)]
    if missing:
        raise ValueError(f"site.css sections not found: {', '.join(missing)}")
    kept = "\n".join(text for title, text in found if title.startswith(SECTIONS))
    kept = kept.replace("main.page a.", "main a.")
    header = "/* Generated by scripts/ce/foray_ce/theme.py from assets/styles/site.css. Do not edit by hand. */\n"
    return header + ICON_LINK.sub("main a", kept) + "\n" + PAGE_CSS + BANNER_CSS


def build_slot(root):
    """The header slot markup, with the banner pointing at its upload."""
    sys.path.insert(0, str(root / "scripts/ce"))
    from foray_ce import blocks, chrome, inventory, site

    foray = site.Site(str(root))
    header = chrome.read((root / foray.home).read_text(encoding="utf-8"))
    banner = blocks.resolver(inventory.build(foray, hash_files=False))(header.banner[0])
    if not banner:
        raise ValueError(f"banner {header.banner[0]} is not an available file")
    return chrome.header_slot(header, f"/f/{banner['slug']}")


if __name__ == "__main__":
    TARGET.write_text(build(SOURCE.read_text(encoding="utf-8")), encoding="utf-8")
    SLOT_TARGET.write_text(build_slot(ROOT), encoding="utf-8")
