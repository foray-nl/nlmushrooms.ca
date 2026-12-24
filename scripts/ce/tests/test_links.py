from foray_ce import links, site as sitelib


def test_legacy_path_only_for_relative_links():
    assert links.legacy_path("current_issue.html") == "/current_issue.html"
    assert links.legacy_path("articles/a%20b.pdf#p2") == "/articles/a b.pdf"
    for url in ("/x.html", "https://a.test/x", "#top", "mailto:a@b.test", "//cdn.test/x", ""):
        assert links.legacy_path(url) is None


def test_rewrites_pages_and_files_and_reports_the_rest(site_root):
    s = sitelib.Site(site_root)
    uploads = [{"path": "articles/a.pdf", "slug": "a-article", "status": "ok"}]
    rewrite, report = links.make_rewriter(s, uploads)
    html = ('<a href="foray_2025.html#top">f</a> <a href="omphalina">o</a> <a href="articles/a.pdf">p</a> '
            '<a href="nope.html">n</a> <a href="https://x.test/">e</a> <img src="images/x.png">')
    out = rewrite(html, "omphalina_2021.html")
    assert 'href="/en/past-forays/foray-2025#top"' in out
    assert 'href="/en/publications/omphalina"' in out
    assert 'href="/f/a-article"' in out
    assert 'href="nope.html"' in out and 'href="https://x.test/"' in out and 'src="images/x.png"' in out
    assert report.summary() == {"rewritten": 3, "unresolved": 1, "inline_images": 1}
