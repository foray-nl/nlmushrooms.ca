#!/usr/bin/env python3
"""Accessibility and keyboard check of a Community Engine platform (read-only).

    python3 scripts/ce/a11y_check.py --base http://ce-hosted.localhost:3001/en \
        --axe /path/to/axe.min.js --out tmp/ce/a11y.json

Runs axe-core (WCAG 2.0/2.1 A and AA) on the whole page at desktop and phone widths, in light and dark colour
schemes (--schemes), then checks with the
keyboard that every navigation menu opens, is reachable and closes, that focus stays visible, and that the
"Read online" control opens the reader. Exit 1 when anything fails.
"""
import argparse
import json
import os
import sys

DEFAULT_PATHS = [
    "/", "/past-forays", "/past-forays/foray-2025", "/foray-2026", "/publications/omphalina",
    "/publications/omphalina/volumes/17", "/publications/omphalina/volumes/17/issues/1", "/omphalina/search", "/contributors", "/about-us/mission",
    "/about-us/contacts", "/membership", "/science", "/species-list-explanations", "/resources/fungal-websites",
]
WIDTHS = [(1440, 900), (430, 900)]
TAGS = ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"]

FOCUS_JS = """() => {
  const el = document.activeElement;
  if (!el || el === document.body) return null;
  const s = getComputedStyle(el), r = el.getBoundingClientRect();
  return { tag: el.tagName, text: (el.innerText || el.getAttribute('aria-label') || el.title || '').trim().slice(0, 60),
           ring: (s.outlineStyle !== 'none' && parseFloat(s.outlineWidth) > 0) || s.boxShadow !== 'none'
                 || s.textDecorationLine.includes('underline'),
           seen: r.width > 0 && r.height > 0 };
}"""


def load(page, url, attempts=6):
    """Open url, reloading until no request fails: a half-loaded page gives false results."""
    failed = []

    def note(request):
        if "ERR_ABORTED" not in (request.failure or ""):  # requests the previous page still had open
            failed.append(request.url)

    page.on("requestfailed", note)
    try:
        for _ in range(attempts):
            failed.clear()
            response = page.goto(url, timeout=300000, wait_until="load")
            page.wait_for_timeout(3000)
            if not failed:
                return response, True
        return response, False
    finally:
        page.remove_listener("requestfailed", note)


def colour_pairs(nodes):
    """One example target per failing text/background pair, so a contrast report names every colour to fix."""
    pairs = {}
    for node in nodes:
        for check in node.get("any", []):
            data = check.get("data") or {}
            if "fgColor" in data:
                pair = f"{data['fgColor']} on {data.get('bgColor')}"
                pairs.setdefault(pair, " ".join(map(str, node["target"]))[:140])
    return pairs


def run_axe(page, axe_path):
    page.add_script_tag(path=axe_path)
    found = page.evaluate(
        "tags => axe.run(document, {runOnly: {type: 'tag', values: tags}}).then(r => r.violations)", TAGS)
    return [{"id": v["id"], "impact": v["impact"], "count": len(v["nodes"]),
             "targets": [" ".join(map(str, n["target"])) for n in v["nodes"][:4]],
             "summary": v["nodes"][0].get("failureSummary", "")[:300], "colors": colour_pairs(v["nodes"])} for v in found]


def focus_walk(page, steps=40):
    """Tab through the page; report focused controls that show no focus indicator or are invisible."""
    problems, reached = [], 0
    for _ in range(steps):
        page.keyboard.press("Tab")
        info = page.evaluate(FOCUS_JS)
        if not info:
            continue
        reached += 1
        if not info["seen"] or not info["ring"]:
            problems.append(info)
    if reached < 5:
        problems.append({"text": f"only {reached} controls reachable by Tab"})
    return problems


def menu_check(page):
    """Open each navigation dropdown with Enter, Tab into it, close it with Escape."""
    problems = []
    toggles = page.locator("nav .dropdown-toggle:visible")
    for index in range(toggles.count()):
        toggle = toggles.nth(index)
        name = toggle.inner_text().strip() or toggle.get_attribute("aria-label") or f"menu {index}"
        toggle.focus()
        page.keyboard.press("Enter")
        page.wait_for_timeout(400)
        if toggle.get_attribute("aria-expanded") != "true":
            problems.append(f"{name}: Enter does not open it")
            continue
        page.keyboard.press("Tab")
        if not page.evaluate("() => !!document.activeElement.closest('.dropdown-menu')"):
            page.keyboard.press("ArrowDown")
        if not page.evaluate("() => !!document.activeElement.closest('.dropdown-menu')"):
            problems.append(f"{name}: items not reachable")
        page.keyboard.press("Escape")
        page.wait_for_timeout(300)
        if toggle.get_attribute("aria-expanded") == "true":
            problems.append(f"{name}: Escape does not close it")
    return problems


def reader_check(page):
    control = page.get_by_role("button", name="Read online")
    if not control.count():
        control = page.get_by_role("link", name="Read online")
    if not control.count():
        return []
    before = page.locator("iframe, canvas").count()
    control.first.focus()
    page.keyboard.press("Enter")
    page.wait_for_timeout(8000)
    # On narrow screens the block may hand over to the full-page viewer instead of opening inline.
    if "viewer.html" in page.url or page.locator("iframe, canvas").count() > before:
        return []
    return ["Read online does not open the reader"]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", required=True, help="site URL including the locale, e.g. https://host/en")
    parser.add_argument("--axe", required=True, help="path to axe.min.js")
    parser.add_argument("--paths", nargs="*", default=DEFAULT_PATHS)
    parser.add_argument("--schemes", nargs="*", default=["light", "dark"], choices=["light", "dark"])
    parser.add_argument("--out")
    args = parser.parse_args(argv)
    from playwright.sync_api import sync_playwright

    report = []
    with sync_playwright() as p:
        browser = p.chromium.launch()
        for scheme, (width, height) in [(s, size) for s in args.schemes for size in WIDTHS]:
            page = browser.new_page(viewport={"width": width, "height": height}, bypass_csp=True, color_scheme=scheme)
            for path in args.paths:
                url = args.base.rstrip("/") + path
                response, complete = load(page, url)
                row = {"path": path, "scheme": scheme, "width": width, "status": response.status if response else None,
                       "complete": complete, "axe": run_axe(page, args.axe)}
                if width < 992:
                    toggler = page.locator(".navbar-toggler:visible").first
                    if toggler.count():
                        toggler.focus()
                        page.keyboard.press("Enter")
                        page.wait_for_timeout(600)
                row["menus"] = menu_check(page) if path == "/" else []
                if path == "/" or path.endswith("issues/1"):
                    load(page, url)
                    row["focus"] = focus_walk(page)
                if path.endswith("issues/1"):
                    row["reader"] = reader_check(page)
                report.append(row)
                print(scheme, width, path, row["status"], [f"{v['id']}x{v['count']}" for v in row["axe"]],
                      row["complete"], row["menus"], len(row.get("focus", [])), row.get("reader", ""), flush=True)
            page.close()
        browser.close()
    if args.out:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        with open(args.out, "w", encoding="utf-8") as handle:
            json.dump(report, handle, indent=2)
    failed = [r for r in report if r["status"] != 200 or not r["complete"] or r["axe"] or r["menus"] or r.get("focus") or r.get("reader")]
    print(json.dumps({"pages": len(report), "with_problems": len(failed)}))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
