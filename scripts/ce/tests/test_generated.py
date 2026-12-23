from foray_ce import generated, inventory, packet, redirects, site as sitelib
from conftest import write

PAGE = """<html><head><meta name="description" content="{desc}"></head><body><main class="page">
<nav class="page-breadcrumb"><ol class="breadcrumb">{crumbs}<li class="breadcrumb-item active" aria-current="page">{name}</li></ol></nav>
<section class="content"><h1>{name}</h1>{extra}</section></main></body></html>"""


def crumbs(*links):
    return "".join(f'<li class="breadcrumb-item"><a href="{h}">x</a></li>' for h in links)


def build_tree(root):
    write(root, "omphalina/volume-2/index.html", PAGE.format(desc="V2", name="Volume 2", extra="",
          crumbs=crumbs("/", "omphalina.html")))
    write(root, "omphalina/volume-2/issue-1.html", PAGE.format(desc="I1", name="Issue 1",
          crumbs=crumbs("/", "omphalina.html", "omphalina/volume-2/"),
          extra='<a class="work-picture" href="x" tabindex="-1" aria-hidden="true">'
                '<img src="images/omphalina/pages/2-1/page-3.jpg" alt=""></a>'
                '<a href="assets/vendor/pdfjs-1/web/viewer.html?file=/omphalina/volume-2/i.pdf#page=3">read</a>'))
    write(root, "omphalina/volume-2/i.pdf", binary=b"%PDF-1.4 z")
    write(root, "images/omphalina/pages/2-1/page-3.jpg", binary=b"thumb")
    write(root, "layout/contributors.yml", """
        - {name: Ann Author, slug: ann-author, aliases: [A. Author], listed: true}
        - {name: Hidden Person, slug: hidden-person, aliases: [], listed: false}
    """)
    write(root, "layout/contributor-credits.yml", """
        "2-1":
          - {name: A. Author, role: author, title: One}
          - {name: Ann Author, role: author, title: Two}
          - {name: Hidden Person, role: editor}
          - {role: unread, page: 3}
    """)


def test_generated_pages_keep_their_address_and_stay_out_of_navigation(site_root):
    build_tree(site_root)
    s = sitelib.Site(site_root)
    assert s.path("omphalina/volume-2/index.html") == "omphalina/volume-2"
    assert s.path("omphalina/volume-2/issue-1.html") == "omphalina/volume-2/issue-1"
    assert s.pages["omphalina/volume-2/issue-1.html"]["parent"] == "omphalina/volume-2/index.html"
    files, _blobs, _gaps = packet.build(s, inventory.build(s))
    linked = [r["refs"].get("linkable", "") for r in files["records/navigation_items.yml"][1]]
    assert not any("volume-2" in ref for ref in linked)


def test_issue_page_links_files_and_thumbnails_through_uploads(site_root):
    build_tree(site_root)
    s = sitelib.Site(site_root)
    files, _blobs, _gaps = packet.build(s, inventory.build(s))
    html = next(r for r in files["records/content_blocks.yml"][1]
                if r["key"].startswith("omphalina/volume-2/issue-1."))["translations"]["en"]["content"]
    assert 'src="/f/omphalina-pages-2-1-page-3"' in html
    assert 'href="/f/i#page=3"' in html
    assert "tabindex" not in html and '<span class="work-picture">' in html
    assert any(r["key"] == "omphalina-pages-2-1-page-3" for r in files["records/uploads.yml"][1])


def test_issue_page_reader_button_becomes_a_reader_block(site_root):
    build_tree(site_root)
    button = ('<a class="issue-button issue-button-primary" href="assets/vendor/pdfjs-1/web/viewer.html?file='
              '/omphalina/volume-2/i.pdf" data-reader="Omphalina Volume 2, Issue 1">Read online</a>')
    write(site_root, "omphalina/volume-2/issue-1.html",
          PAGE.format(desc="I1", name="Issue 1", extra=f"<p>{button}</p>",
                      crumbs=crumbs("/", "omphalina.html", "omphalina/volume-2/")))
    s = sitelib.Site(site_root)
    files, _blobs, _gaps = packet.build(s, inventory.build(s))
    blocks = files["records/content_blocks.yml"][1]
    reader = next(r for r in blocks if r["attributes"]["type"].endswith("PdfReaderBlock"))
    assert reader["refs"] == {"upload": "upload:i"}
    assert reader["translations"]["en"]["label"] == "Omphalina Volume 2, Issue 1"
    assert not any("Read online" in str(r.get("translations")) for r in blocks)


def test_unlisted_people_get_no_record_and_credits_are_deduplicated(site_root):
    build_tree(site_root)
    s = sitelib.Site(site_root)
    files, _blobs, _gaps = packet.build(s, inventory.build(s))
    assert [r["key"] for r in files["records/people.yml"][1]] == ["ann-author"]
    rows = files["records/authorships.yml"][1]
    assert [r["key"] for r in rows] == ["ann-author/2-1/author"]
    assert rows[0]["refs"] == {"author": "person:ann-author", "authorable": "page:omphalina/volume-2/issue-1"}


def test_static_redirects_are_followed_in_one_hop(site_root):
    build_tree(site_root)
    write(site_root, "_redirects", "/current.html /omphalina/volume-2/issue-1.html 302\n")
    write(site_root, "netlify.toml", '[[redirects]]\n from = "/old issue"\n to = "/current.html"\n status = 301\n'
                                     '[[redirects]]\n from = "/v2.html"\n to = "/omphalina/volume-2/"\n status = 301\n')
    s = sitelib.Site(site_root)
    got = {e["from"]: (e["to"], e["status"]) for e in redirects.build(s, inventory.build(s))}
    assert got["/current.html"] == ("/en/omphalina/volume-2/issue-1", 302)
    assert got["/old issue"] == ("/en/omphalina/volume-2/issue-1", 302)
    assert got["/v2.html"] == ("/en/omphalina/volume-2", 301)
    assert generated.fixed_path("contributors/index.html") == "contributors"
