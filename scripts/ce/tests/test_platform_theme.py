"""The Foray theme tokens must be valid CE theme settings and readable (WCAG AA)."""
import json
import re
from pathlib import Path

import pytest
from foray_ce import theme

DATA = Path(__file__).resolve().parents[1] / "data" / "platform_theme.json"
PAIRS = [("primary_text", "primary"), ("navbar_link", "navbar_bg"), ("footer_link", "footer_bg"),
         ("body_text", "band"), ("link", "band"),
         ("secondary_text", "secondary"), ("nav_active_text", "nav_active_bg"), ("section_nav_text", "section_nav_bg")]
CHOICES = {"font", "heading_size", "email_link_icon", "content_width", "header_layout"}


def luminance(hex_color):
    channels = []
    for i in (1, 3, 5):
        c = int(hex_color[i:i + 2], 16) / 255
        channels.append(c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4)
    return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]


def ratio(fg, bg):
    hi, lo = sorted((luminance(fg), luminance(bg)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


def test_tokens_are_hex_and_known_font():
    theme = json.loads(DATA.read_text())["theme"]
    assert theme["font"] == "tahoma"
    for key, value in theme.items():
        if key not in CHOICES:
            assert re.fullmatch(r"#[0-9a-f]{6}", value), key


def test_foray_pairs_meet_aa():
    theme = json.loads(DATA.read_text())["theme"]
    for fg, bg in PAIRS:
        assert ratio(theme[fg], theme[bg]) >= 4.5, (fg, bg)


def test_platform_css_is_current_and_leaves_page_chrome_to_ce():
    css = theme.TARGET.read_text(encoding="utf-8")
    assert css == theme.build(theme.SOURCE.read_text(encoding="utf-8")), "run scripts/ce/foray_ce/theme.py"
    for chrome in (".site-footer", ".page-breadcrumb", "\nbody {"):
        assert chrome not in css
    # The theme colours the current item and draws the header; only weight, shape and one exception remain.
    assert all(any(k in line for k in ("foray-poster", "font-weight: 600", "::before")) for line in css.splitlines() if ".navbar" in line)
    assert 'main a[href^="http"]:where' in css
    assert "\na[target=" not in css


def test_header_data_lists_the_social_accounts():
    header = json.loads(theme.HEADER_TARGET.read_text(encoding="utf-8"))
    assert header["banner"]
    assert [s["platform_name"] for s in header["social"]] == ["Facebook", "Instagram", "Flickr"]


def test_a_renamed_section_fails_loudly():
    with pytest.raises(ValueError):
        theme.build("/* Something else */\n.x { color: red; }\n")


def test_copied_site_colours_follow_the_colour_mode():
    from foray_ce import theme

    out = theme.follow_colour_mode(".card { background: #fff; border: 1px solid #d9d9d9; color: #243542; }\n"
                                   ".button { background: #243542; color: #fff; }")
    assert "var(--bs-body-bg)" in out and "var(--bs-border-color)" in out and "var(--bs-emphasis-color)" in out
    assert ".button { background: #243542; color: #fff; }" in out
