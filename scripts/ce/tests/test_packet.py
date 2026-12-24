import json
import os

import pytest
import yaml

import seed_packet
from foray_ce import blocks, editor, inventory, packet, site
from conftest import write


@pytest.fixture
def built(site_root):
    write(site_root, "netlify.toml", '[[redirects]]\n from = "/page40.html"\n to = "/omphalina_2021.html"\n status = 301\n')
    s = site.Site(site_root)
    uploads = inventory.build(s)
    files, blobs, gaps = packet.build(s, uploads)
    return s, uploads, files, blobs, gaps


def by_key(recs):
    return {r["key"]: r for r in recs}


def records(files, name):
    return files[f"records/{name}.yml"][1]


def test_pages_nest_by_slug_with_blocks_and_page_blocks(built):
    files = built[2]
    pages = by_key(records(files, "pages"))
    page = pages["past-forays/foray-2025"]
    assert page["attributes"]["slug"] == "past-forays/foray-2025" and "parent" not in page.get("refs", {})
    assert page["refs"]["community"] == "community:foray-nl"
    assert page["translations"]["en"]["title"] == "Foray 2025"
    assert "meta_description" in page["attributes"] and "seo_title" not in page["attributes"]
    blocks = by_key(records(files, "content_blocks"))
    block = blocks["past-forays/foray-2025.b0"]
    assert block["attributes"]["type"] == "BetterTogether::Content::RichText"
    assert "<h1>foray_2025</h1>" in block["translations"]["en"]["content"]
    link = by_key(records(files, "page_blocks"))["past-forays/foray-2025/0"]
    assert link["refs"] == {"page": "page:past-forays/foray-2025", "block": "content_block:past-forays/foray-2025.b0"}
    assert link["position"] == 0
    assert "home" in pages and files["records/pages.yml"][0] == "page"


def test_nested_pages_carry_a_search_title_without_the_site_name(built):
    pages = {r["key"]: r["translations"]["en"] for r in records(built[2], "pages")}
    nested = [texts for texts in pages.values() if "seo_title" in texts]
    assert nested
    assert all(not t["seo_title"].endswith("| Foray Test") for t in nested)


def test_seo_title_nests_nearest_first(built):
    s = built[0]
    assert packet.seo_title(s, "foray_2025.html") == "Foray 2025 | Past Forays | Foray Test"
    assert packet.seo_title(s, "index.html") == "Foray Test"


def test_gaps_logged_against_deficiency_numbers(built):
    gaps = {g["id"]: g for g in built[4].as_list()}
    assert "html-block-tag-table" not in gaps and "page-position" not in gaps
    assert gaps["social-flickr"]["deficiency"] == 2 and "legacy-links-in-content" not in gaps and gaps["links-rewritten"]["count"] == 1
    assert gaps["blob-licence-unknown"]["deficiency"] == 3 and gaps["platform-target"]["deficiency"] == 6


def test_events_use_ce_fields_and_card_art_becomes_the_cover_image(built):
    files = built[2]
    events = by_key(records(files, "events"))
    assert events["foray-2021"]["attributes"]["status"] == "cancelled"
    assert events["foray-2025"]["attributes"]["status"] == "confirmed"
    assert not {"year", "venue", "area", "review_note"} & set(events["foray-2025"]["attributes"])
    assert events["foray-2025"]["refs"] == {"main_page": "page:past-forays/foray-2025"}
    assert events["foray-2025"]["attributes"]["place_name"] == "Pinchgut Lake, West"
    assert events["foray-2025"]["attributes"]["date_precision"] == "day"
    assert events["foray-2025"]["attributes"]["ends_at"].startswith("2025-09-28T23:59:59-02:30")


def test_social_accounts_hang_off_a_community_contact_detail(built):
    files = built[2]
    assert by_key(records(files, "contact_details"))["main"]["refs"] == {"contactable": "community:foray-nl"}
    social = records(files, "social_media_accounts")[0]
    assert social["refs"] == {"contact_detail": "contact_detail:main"} and "platform_name" in social["attributes"]


def test_redirects_carry_from_path_as_an_attribute_under_a_hash_key(built):
    redirect = records(built[2], "redirects")[0]
    assert redirect["attributes"]["from_path"].startswith("/") and "/" not in redirect["key"]
    assert redirect["attributes"]["source"] == "seed" and "match" not in redirect["attributes"]


def test_all_refs_resolve_inside_the_packet(built):
    files = built[2]
    keys = {(rtype, r["key"]) for rtype, recs in files.values() for r in recs}
    for _t, recs in files.values():
        for rec in recs:
            for value in (rec.get("refs") or {}).values():
                assert tuple(value.split(":", 1)) in keys, (rec["key"], value)


def test_keys_follow_the_spec_pattern_and_records_hold_only_spec_fields(built):
    import re
    allowed = {"key", "attributes", "translations", "refs", "files", "position"}
    for _t, recs in built[2].values():
        for rec in recs:
            assert re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,254}", rec["key"]), rec["key"]
            assert set(rec) <= allowed


def test_only_types_with_a_position_column_carry_a_position(built):
    # CE registry: only page_block and navigation_item declare `position`; the planner rejects it elsewhere.
    for _t, (kind, recs) in built[2].items():
        if kind not in ("page_block", "navigation_item"):
            assert all("position" not in rec for rec in recs), kind


def test_extract_body_nested_divs_and_home():
    html = '<main><div class="page-body"><div><p>a</p></div><p>b</p></div></main>'
    assert packet.extract_body(html) == "<div><p>a</p></div><p>b</p>"
    home = '<main class="home"><!-- layout:breadcrumb --><nav></nav><!-- /layout:breadcrumb --><h1>x</h1></main>'
    assert packet.extract_body(home) == "<h1>x</h1>"


def test_manifest_lists_every_file_and_blob(built, site_root):
    s, _u, files, blobs, _g = built
    text, man = packet.render(s, files, blobs, site_root)
    paths = {e["path"] for e in man["files"]}
    assert {"packet.yml", "records/pages.yml"} <= paths
    assert sum(p.startswith("blobs/") for p in paths) == len(blobs)
    env = yaml.safe_load(text["packet.yml"])["better_together"]
    assert env["version"] == "2.0" and env["packet"]["mode"] == "add_only" and "target" not in env["packet"]
    assert env["packet"]["records"] == sorted(files)


def test_cli_dry_run_writes_nothing(site_root, tmp_path, capsys):
    write(site_root, "netlify.toml", "")
    out = tmp_path / "pk"
    assert seed_packet.main(["--root", site_root, "--out", str(out), "--dry-run"]) == 0
    assert not out.exists()
    assert json.loads(capsys.readouterr().out)["blobs"] == 7


def test_cli_writes_packet_with_hardlinked_blobs(site_root, tmp_path):
    write(site_root, "netlify.toml", "")
    out = tmp_path / "pk"
    assert seed_packet.main(["--root", site_root, "--out", str(out)]) == 0
    man = json.loads((out / "MANIFEST.json").read_text())
    blob = next(e for e in man["files"] if e["path"].startswith("blobs/"))
    assert (out / blob["path"]).stat().st_size == blob["size"]
    assert (tmp_path / "pk.gaps.json").exists() and not (out / "gaps.json").exists()
    again = tmp_path / "pk2"
    assert seed_packet.main(["--root", site_root, "--out", str(again), "--blobs", "none"]) == 0
    assert not (again / "blobs").exists()


def test_pointer_files_fail_with_exit_3(site_root, tmp_path):
    write(site_root, "netlify.toml", "")
    with open(site_root + "/anncum_1.pdf", "wb") as handle:
        handle.write(b"version https://git-lfs.github.com/spec/v1\noid sha256:aa\nsize 9\n")
    assert seed_packet.main(["--root", site_root, "--dry-run"]) == 3
    assert seed_packet.main(["--root", site_root, "--dry-run", "--allow-pointers"]) == 0


def test_out_inside_repo_must_be_tmp(site_root):
    write(site_root, "netlify.toml", "")
    with pytest.raises(SystemExit):
        seed_packet.main(["--root", site_root, "--out", os.path.join(site_root, "images", "pk")])
    assert seed_packet.main(["--root", site_root, "--out", os.path.join(site_root, "tmp", "pk"), "--blobs", "none"]) == 0


def test_output_validates_against_cc_schemas_when_available(built, site_root):
    """Set SEED_SCHEMA_DIR to the CE config/seeds/schema directory to check against the real JSON Schemas."""
    jsonschema = pytest.importorskip("jsonschema")
    schema_dir = os.environ.get("SEED_SCHEMA_DIR")
    if not schema_dir or not os.path.isdir(schema_dir):
        pytest.skip("SEED_SCHEMA_DIR not set")
    load = lambda n: json.load(open(os.path.join(schema_dir, f"{n}.schema.json")))  # noqa: E731
    s, _u, files, blobs, _g = built
    text, man = packet.render(s, files, blobs, site_root)
    jsonschema.validate(yaml.safe_load(text["packet.yml"])["better_together"], load("envelope"))
    jsonschema.validate(man, load("manifest"))
    for rel in files:
        jsonschema.validate(yaml.safe_load(text[rel]), load("records"))


def test_images_are_image_blocks_not_uploads(built):
    files = built[2]
    uploads = records(files, "uploads")
    assert uploads and all(r["files"][0]["attachment"] == "file" for r in uploads)
    blocks = records(files, "content_blocks")
    images = [b for b in blocks if b["attributes"]["type"] == "BetterTogether::Content::Image"]
    for image in images:
        assert image["files"][0]["attachment"] == "media" and image["key"].startswith("image/")
    keys = [b["key"] for b in blocks]
    assert len(keys) == len(set(keys))


def test_card_linking_to_an_upload_is_one_download_with_a_preview_image():
    from foray_ce import blocks

    card = blocks.Card(image=blocks.Image(src="img/cover.jpg", alt="", href=None), href="/f/issue-1",
                       label="Issue 1", text="Spring")
    gaps = type("G", (), {"add": lambda *a, **k: None})()
    parts = packet.card_parts(card, {"issue-1": {"title": "Issue 1"}}, gaps)
    assert [p[0] for p in parts] == ["download"]

    item = {"slug": "cover", "sha256": "ab" * 32, "path": "x", "size": 1, "content_type": "image/jpeg",
            "filename": "cover.jpg"}
    blocks_out, blobs = [], {}
    key = packet.emit_block(parts[0], "p.b0", blocks_out, {}, blobs, "owner", lambda src: item)
    rec = blocks_out[0]
    assert key == rec["key"] and rec["attributes"]["type"].endswith("FileDownloadBlock")
    assert rec["files"][0]["attachment"] == "preview_image" and item["sha256"] in blobs


def test_header_menu_follows_the_site_navigation_and_home_panels_are_editable(site_root):
    write(site_root, "index.html", """<html><body><header><img src="images/poster.png" alt="Banner">
      <a class="social-link" href="https://www.facebook.com/ForayNL" aria-label="Facebook"><i class="fa-brands fa-facebook"></i></a>
      </header><nav><ul class="navbar-nav">
      <li><a class="nav-link" href="/">Home</a></li>
      <li><button class="nav-link dropdown-toggle">About Us</button><ul>
        <li><a class="dropdown-item" href="omphalina.html">Omph</a></li></ul></li></ul></nav>
      <main class="home"><section class="panel about"><img src="images/share/f25.jpg" alt=""><p>Hi</p></section></main></body></html>""")
    s = site.Site(site_root)
    files, _blobs, _gaps = packet.build(s, inventory.build(s))
    menu = [r for r in files["records/navigation_items.yml"][1] if r["key"].startswith("menu/")]
    assert [r["translations"]["en"]["title"] for r in menu] == ["Home", "About Us", "Omph"]
    assert [r["attributes"].get("url") for r in menu] == ["/en", None, "/en/publications/omphalina"]
    assert menu[2]["refs"]["parent"] == "navigation_item:menu/1"
    home = [r for r in files["records/page_blocks.yml"][1] if r["refs"]["page"] == "page:home"]
    blocks = {f"content_block:{r['key']}": r for r in files["records/content_blocks.yml"][1]}
    shown = [blocks[r["refs"]["block"]] for r in home]
    assert [b["attributes"]["type"].rsplit("::", 1)[-1] for b in shown] == ["RichText"]
    assert shown[0]["attributes"]["css_settings"]["css_classes"] == "my-2 home-about"
    assert 'src="/f/f25"' in shown[0]["translations"]["en"]["content"]
    assert {"poster", "f25"} <= {r["key"] for r in files["records/uploads.yml"][1]}


def test_reader_replaces_the_download_link_beside_it():
    body = ('<a class="issue-cover" href="o/a.pdf">cover</a><p><!--BLOCK:0--> '
            '<a class="issue-button" href="o/a.pdf" target="_blank">Download PDF<span> (3 MB)</span></a></p>')
    assert packet.READER_DOWNLOAD.sub(lambda m: m.group(1), body) == (
        '<a class="issue-cover" href="o/a.pdf">cover</a><p><!--BLOCK:0--></p>')


def test_image_block_with_a_class_is_its_own_block():
    item = {"slug": "poster", "path": "images/p.png", "sha256": "0" * 64, "size": 1, "title": "P", "kind": "image", "content_type": "image/png", "filename": "p.png"}
    seen = {}
    plain, _ = packet.image_block(item, "Poster", {}, "Org", seen)
    classed, rec = packet.image_block(item, "Poster", {}, "Org", seen, "foray-poster")
    assert plain != classed
    assert rec["attributes"]["css_settings"] == {"css_classes": "foray-poster"}



def test_editor_keeps_text_and_turns_what_it_would_drop_into_paragraphs():
    segments = editor.convert(
        '<section class="content"><dl class="issue-facts"><dt>Editor</dt><dd>Sara</dd></dl>'
        '<address>16 Lane<br>Torbay</address><p>By <time datetime="2003">2003</time> '
        '<span class="visually-hidden">hidden</span></p>'
        '<img src="/f/cover" alt="Cover"><ul class="work-list"><li><span><img src="/f/t" alt="" width="300" height="390">'
        '</span><div><a href="/en/x#page-6">Slugs</a><br><span>June</span></div></li></ul></section>')
    assert segments[0] == ("text", "<p><strong>Editor:</strong> Sara</p><p>16 Lane<br>Torbay</p><p>By 2003</p>", [])
    assert segments[1] == ("image", "/f/cover", "Cover", [])
    assert '<img src="/f/t" alt="" width="150" height="195">' in segments[2][1]
    assert '<a href="/en/x">Slugs</a>' in segments[2][1]


def test_editor_leaves_tables_as_html():
    assert editor.convert("<table><tr><td>a</td></tr></table>") is None


def test_section_pages_share_a_side_menu(site_root):
    s = site.Site(site_root)
    files, _blobs, _gaps = packet.build(s, inventory.build(s))
    areas = [r["key"] for r in files["records/navigation_areas.yml"][1] if r["key"].startswith("section-")]
    for page in files["records/pages.yml"][1]:
        if "sidebar_nav" in page["refs"]:
            assert page["refs"]["sidebar_nav"].split(":", 1)[1] in areas


def test_a_cover_class_stays_on_the_cover_and_off_the_text_around_it():
    from foray_ce import editor

    segments = editor.convert('<h1>Volume 1</h1><div><a class="issue-cover" href="/a.pdf">'
                              '<img src="a.jpg" alt="Cover"></a></div><p>After</p>')

    classes = {(kind, rest[0]): rest[-1] for kind, *rest in segments}
    assert classes[("image", "a.jpg")] == ["issue-cover"]
    assert [c for (kind, _), c in classes.items() if kind == "text"] == [[], []]


def test_a_card_linking_to_a_page_keeps_its_words():
    card = blocks.Card(blocks.Image("images/forays/2025.jpg", "Poster", None), "/en/omphalina/volume-17/issue-1",
                       "2025: Report", "", title="2025", link_text="Report", body="Pinchgut Lake",
                       size=("420", "544"))
    [(kind, html)] = packet.card_parts(card, {}, None)
    assert kind == "html"
    assert "<h3>2025</h3><p>Pinchgut Lake</p>" in html
    assert '<a href="/en/omphalina/volume-17/issue-1">Report</a>' in html


def test_a_picture_inside_page_text_gets_its_own_upload():
    item = {"slug": "2025", "status": "ok", "title": "Poster", "path": "images/forays/2025.jpg", "sha256": "abc", "filename": "2025.jpg",
            "size": 10, "content_type": "image/jpeg"}
    blocks = [{"key": "b", "translations": {"en": {"content": '<p><img src="/f/2025" alt=""></p>'}}}]
    recs, blobs = [], {}
    packet.add_inline_uploads(blocks, [item], recs, blobs, "Owner")
    packet.add_inline_uploads(blocks, [item], recs, blobs, "Owner")
    assert [r["key"] for r in recs] == ["2025"]
    assert blobs["abc"]["source"] == "images/forays/2025.jpg"


def test_a_card_whose_cover_is_already_an_upload_link_is_still_read_as_a_card():
    markup = ('<li class="media-card"><div><h3>Volume 17</h3><p><a href="/en/omphalina/volume-17">Browse</a></p></div>'
              '<img src="/f/covers-volume-17" alt="" width="600" height="777"></li>')
    card = blocks.read_card(markup, lambda _src: None)
    [(_kind, html)] = packet.card_parts(card, {}, None)
    assert html.index('src="/f/covers-volume-17"') < html.index("<h3>Volume 17</h3>")


def test_a_titled_card_with_a_link_is_a_card_block():
    card = blocks.Card(blocks.Image("images/forays/2007.jpg", "Cover", None), "/f/2007-report", "2007: Report", "",
                       title="2007", link_text="Report (PDF)", body="Burry Heights")
    item = {"slug": "2007", "sha256": "ab" * 32, "path": "images/forays/2007.jpg", "size": 1,
            "content_type": "image/jpeg", "filename": "2007.jpg"}
    [part] = packet.card_parts(card, {"2007-report": {"title": "Report"}}, None, lambda _src: item)
    out, blobs = [], {}
    packet.emit_block(part, "p.b0", out, {}, blobs, "Owner", lambda _src: item)
    assert out[0]["attributes"]["type"].endswith("CardBlock")
    assert out[0]["translations"]["en"] == {"heading": "2007", "link_url": "/f/2007-report",
                                            "link_label": "Report (PDF)", "body_text": "Burry Heights"}
    assert out[0]["files"][0]["attachment"] == "media" and item["sha256"] in blobs


def test_contributor_letter_links_point_at_the_ce_heading_anchors():
    from foray_ce import editor

    [segment] = editor.convert('<p class="contributor-letters"><a href="/en/contributors#letter-a">A</a></p>')
    assert '<a href="/en/contributors#section-a">A</a>' in segment[1]
