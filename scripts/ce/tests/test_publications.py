from foray_ce import inventory, packet, publications, redirects, site as sitelib
from conftest import write
from test_generated import build_tree


def build(root):
    build_tree(root)
    write(root, "layout/omphalina.yml", """
        - volume: 2
          year: 2021
          issues:
            - {issue: 1, date: "2021-05", pdf: omphalina/volume-2/i.pdf}
    """)
    write(root, "layout/omphalina-details.yml", """
        "2-1":
          pages: 40
          contents: ["One, by Ann Author", "Two, by Ann Author and Hidden Person", "Notices"]
    """)
    write(root, "layout/contributor-credits.yml", """
        "2-1":
          - {name: A. Author, role: author, title: One, page: 3}
          - {name: Ann Author, role: author, title: Two}
          - {name: Hidden Person, role: author, title: Two}
          - {name: Hidden Person, role: editor}
          - {name: Ann Author, role: photograph, page: 4}
          - {name: A. Author, role: photograph, page: 5}
          - {name: Ann Author, role: photograph, page: 9}
          - {role: unread, page: 3}
    """)
    site = sitelib.Site(root)
    files, _blobs, gaps = packet.build(site, inventory.build(site))
    return site, {rel.split("/")[1][:-4]: {r["key"]: r for r in recs} for rel, (_t, recs) in files.items()}, gaps


def test_volumes_issues_and_articles_become_records(site_root):
    _site, files, _gaps = build(site_root)
    assert list(files["publications"]) == ["omphalina"]
    assert files["publication_volumes"]["omphalina-2"]["attributes"] == {"number": 2, "year": 2021}
    issue = files["publication_issues"]["omphalina-2-1"]
    assert issue["attributes"]["issue_date"] == "2021-05-01" and issue["attributes"]["page_count"] == 40
    assert issue["refs"] == {"volume": "publication_volume:omphalina-2", "upload": "upload:omphalina-ii-1"}
    titles = [a["translations"]["en"]["title"] for a in files["publication_articles"].values()]
    assert titles == ["One", "Two, by Ann Author and Hidden Person", "Notices"]
    assert files["publication_articles"]["omphalina-2-1-01"]["attributes"] == {"start_page": 3}


def test_only_listed_people_are_credited_on_the_issue_and_its_articles(site_root):
    _site, files, _gaps = build(site_root)
    assert list(files["people"]) == ["ann-author"]
    rows = files["authorships"]
    assert set(rows) == {"ann-author/omphalina-2-1/photographer", "ann-author/omphalina-2-1-01/author",
                         "ann-author/omphalina-2-1-02/author"}
    assert rows["ann-author/omphalina-2-1/photographer"]["attributes"]["pages"] == "4-5, 9"
    assert "Hidden" not in str(rows)


def test_record_pages_are_not_planted_and_old_addresses_lead_to_the_records(site_root):
    site, files, _gaps = build(site_root)
    assert not any(key.startswith("omphalina/volume-2") for key in files["pages"])
    got = {e["from"]: e["to"] for e in redirects.build(site, inventory.build(site))}
    assert got["/omphalina/volume-2/issue-1.html"] == "/en/publications/omphalina/volumes/2/issues/1"
    assert got["/omphalina/volume-2/index.html"] == "/en/publications/omphalina/volumes/2"


def test_page_pictures_are_planted_under_their_issue(site_root):
    write(site_root, "images/omphalina/pages/2-1/page-4.jpg", "picture")
    _site, files, _gaps = build(site_root)
    page = files["publication_issue_pages"]["omphalina-2-1-p4"]
    assert page["attributes"] == {"number": 4}
    assert page["refs"] == {"issue": "publication_issue:omphalina-2-1"}
    assert page["files"][0]["attachment"] == "image"


def test_page_list_stops_at_a_whole_entry():
    text, cut = publications.page_list(range(1, 100, 2))
    assert cut and len(text) <= 50 and not text.endswith(",")


def test_the_publication_page_replaces_the_index_page_and_keeps_its_introduction(site_root):
    site, files, _gaps = build(site_root)
    assert "omphalina" not in files["pages"]
    assert files["publication_issues"]["omphalina-2-1"]["translations"]["en"]["title"] == "Omphalina Volume 2, Issue 1"
    got = {e["from"]: e["to"] for e in redirects.build(site, inventory.build(site))}
    assert got["/omphalina.html"] == got["/omphalina"] == "/en/publications/omphalina"


def test_introduction_is_the_text_between_the_heading_and_the_volume_list(tmp_path):
    write(tmp_path, "omphalina.html", '<h1>Title</h1>\n<p>About it.</p>\n<ul>\n  <li><a data-current-issue href="a.html">Now</a></li>'
          '\n  <li><a href="b.html">Back</a></li>\n</ul>\n<h2>Issues</h2>')
    site = type("Site", (), {"root": str(tmp_path)})()
    assert publications.intro(site) == '<p>About it.</p>\n<ul>\n  <li><a href="b.html">Back</a></li>\n</ul>'
    assert publications.intro(site, lambda text, page: f"{page}: {text}").startswith("omphalina.html: <p>")


def test_a_credit_finds_its_own_line_among_shortened_and_repeated_titles():
    contents = ["Species by trail, by Ann Author", "Species by trail - lichens, by Lee Lichen",
                "Irene and pines, by Ann Author", "Irene, by Ann Author",
                "Review, by Ann Author", "Review, by Lee Lichen"]
    rows = [{"name": name, "role": "author", "title": title} for name, title in
            [("Lee Lichen", "Species by trail"), ("Ann Author", "Irene"), ("Lee Lichen", "Review")]]
    found = {a["line"]: [r["name"] for r in a["rows"]] for a in publications._articles(contents, rows)}
    assert found["Species by trail - lichens, by Lee Lichen"] == ["Lee Lichen"]
    assert found["Irene, by Ann Author"] == ["Ann Author"]
    assert found["Review, by Lee Lichen"] == ["Lee Lichen"]
    assert len(found) == len(contents)
