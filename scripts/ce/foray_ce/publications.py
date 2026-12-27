"""Publication, volume, issue, article and credit records from the Omphalina data.

The issues and their contents are records on CE, so the static volume and issue pages are not planted: their old
addresses lead to the record pages. Credits are only for listed people (people.py), and a name stays in an article's
title unless every author named there is credited.
"""
import datetime as dt
import os
import re

from . import site as sitelib

IDENTIFIER = "omphalina"
ISSUE_ROLES = {"editor": "editor", "photograph": "photographer", "art": "artist", "cover": "cover_artist"}
PAGES_LIMIT = 50


def record_paths(volumes):
    """{static page file: CE path} for the index, volume and issue pages the records replace."""
    out = {"omphalina.html": f"publications/{IDENTIFIER}"} if volumes else {}
    for volume in volumes:
        number = volume["volume"]
        base = f"publications/{IDENTIFIER}/volumes/{number}"
        out[f"omphalina/volume-{number}/index.html"] = base
        for issue in volume["issues"]:
            out[f"omphalina/volume-{number}/issue-{issue['issue']}.html"] = f"{base}/issues/{issue['issue']}"
    return out


def intro(site, rewrite=None):
    """The index page's own introduction and links: what sits between its heading and the volume list."""
    path = os.path.join(site.root, "omphalina.html")
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as handle:
        found = re.search(r"</h1>(.*?)<h2", handle.read(), re.S)
    text = found.group(1).strip() if found else ""
    if not text:
        return None
    # A link to today's issue would go stale: the publication page lists the issues itself.
    text = re.sub(r"\s*<li>(?:(?!</li>).)*?data-current-issue(?:(?!</li>).)*</li>", "", text, flags=re.S)
    return rewrite(text, "omphalina.html") if rewrite else text


def _plain(text):
    return re.sub(r"\W+", "", str(text).lower())


def _date(issue):
    value = str(issue.get("date") or "")
    return f"{value}-01" if re.fullmatch(r"\d{4}-\d{2}", value) else (value or None)


def _published_at(date, stamp):
    """Published when the issue is dated, never later than the source commit."""
    if not date:
        return stamp
    then = f"{date}T12:00:00+00:00"
    return then if dt.datetime.fromisoformat(then) <= dt.datetime.fromisoformat(stamp.replace("Z", "+00:00")) else stamp


def page_list(pages):
    """'4, 7-9': sorted page numbers with runs joined, cut at a whole entry to fit the field."""
    runs = []
    for page in sorted(set(pages)):
        if runs and page == runs[-1][1] + 1:
            runs[-1][1] = page
        else:
            runs.append([page, page])
    out = ""
    for first, last in runs:
        entry = str(first) if first == last else f"{first}-{last}"
        joined = f"{out}, {entry}" if out else entry
        if len(joined) > PAGES_LIMIT:
            return out, True
        out = joined
    return out, False


def _match(articles, title, name):
    """The contents line a credit names. Shortened and repeated titles are told apart by the byline."""
    wanted = _plain(title)
    found = [a for a in articles if _plain(a["line"]).startswith(wanted)]
    exact = [a for a in found if _plain(a["line"].rsplit(", by ", 1)[0]) == wanted]
    named = [a for a in found if _plain(name) in _plain(a["line"].rsplit(", by ", 1)[-1])]
    both = [a for a in exact if a in named]
    return next(iter(both or named or exact or found), None)


def _articles(contents, rows):
    """Contents lines in order, each with the credit rows that name it."""
    articles = [{"line": line, "rows": []} for line in contents]
    for row in (r for r in rows if r.get("role") == "author" and r.get("title")):
        match = _match(articles, row["title"], row.get("name") or "")
        if not match:
            match = {"line": row["title"], "rows": []}
            articles.append(match)
        match["rows"].append(row)
    return articles


def _title(article, by_name):
    """The line without its byline once everyone in the byline is credited; otherwise the line as written."""
    line, rows = article["line"], article["rows"]
    if not rows or any(row["name"] not in by_name for row in rows):
        return line
    title = rows[0]["title"]
    byline = line[len(title):] if _plain(line).startswith(_plain(title)) else ""
    rest = _plain(byline)
    if not rest.startswith("by"):
        return line
    rest = rest[2:]
    credited = {by_name[row["name"]] for row in rows}
    names = [name for name, slug in by_name.items() if slug in credited]  # a byline may use any of their names
    for name in sorted(names, key=len, reverse=True):
        rest = rest.replace(_plain(name), "")
    return title if rest.replace("and", "") == "" else line


def build(site, record, ref, uploads_by_path, people, community_key, stamp, gaps, blobs, file_entry, register_blob,
          rewrite=None):
    """Return ({'records/x.yml': (type, [records])}, authorship records)."""
    if not site.omphalina:
        return {}, []
    by_name, unlisted = people
    details = _read(site, "layout/omphalina-details.yml")
    credits = _read(site, "layout/contributor-credits.yml")
    owner = site.meta["organization"]["legal_name"]
    volumes, issues, articles, authorships, page_images = [], [], [], [], []
    seen, unmatched, skipped_roles, cut = set(), set(), 0, 0

    def credit(name, role, kind, key, position, pages=None):
        attrs = {"role": role, "contribution_type": "content"}
        if pages:
            attrs["pages"] = pages
        authorships.append(record(f"{by_name[name]}/{key}/{role}", attrs,
                                  refs={"author": ref("person", by_name[name]), "authorable": ref(kind, key)},
                                  position=position))

    for volume in site.omphalina:
        number = volume["volume"]
        volume_key = f"{IDENTIFIER}-{number}"
        volumes.append(record(volume_key, {"number": number, "year": volume["year"]},
                              refs={"publication": ref("publication", IDENTIFIER)}))
        for issue in volume["issues"]:
            source_key = f"{number}-{issue['issue']}"
            key = f"{IDENTIFIER}-{source_key}"
            extra, rows = details.get(source_key) or {}, credits.get(source_key) or []
            date = _date(issue)
            attrs = {"number": issue["issue"], "privacy": "public", "published_at": _published_at(date, stamp)}
            if date:
                attrs["issue_date"] = date
            if extra.get("pages"):
                attrs["page_count"] = extra["pages"]
            refs = {"volume": ref("publication_volume", volume_key)}
            pdf = uploads_by_path.get(issue["pdf"])
            if pdf:
                refs["upload"] = ref("upload", pdf["slug"])
            else:
                gaps.add(3, "issue-without-pdf", "Issue PDF is not an available upload")
            files = []
            cover = issue.get("thumb") or f"images/omphalina/covers/volume-{number}-issue-{issue['issue']}.jpg"
            if cover in uploads_by_path:
                files.append(file_entry(uploads_by_path[cover], "cover_image"))
                register_blob(blobs, uploads_by_path[cover], owner)
            issues.append(record(key, attrs, {"en": {"title": f"Omphalina Volume {number}, Issue {issue['issue']}"}},
                                 refs, files=files or None))

            prefix = f"images/omphalina/pages/{source_key}/page-"
            for path in sorted(p for p in uploads_by_path if p.startswith(prefix)):
                page = path[len(prefix):].split(".")[0]
                if not page.isdigit():
                    continue
                page_images.append(record(f"{key}-p{int(page)}", {"number": int(page)},
                                          refs={"issue": ref("publication_issue", key)},
                                          files=[file_entry(uploads_by_path[path], "image")]))
                register_blob(blobs, uploads_by_path[path], owner)

            grouped = {}
            for row in rows:
                name, role = row.get("name"), row.get("role")
                if not name or name in unlisted:
                    continue
                if role != "author" and role not in ISSUE_ROLES:
                    skipped_roles += 1
                    continue
                if name not in by_name:
                    unmatched.add(f"{name} ({source_key})")
                    continue
                if role in ISSUE_ROLES:
                    # by slug: two spellings of one name are one credit
                    pages = grouped.setdefault((by_name[name], ISSUE_ROLES[role]), (name, []))[1]
                    if str(row.get("page") or "").isdigit():
                        pages.append(int(row["page"]))
            for position, ((_slug, role), (name, pages)) in enumerate(grouped.items()):
                text, was_cut = page_list(pages)
                cut += was_cut
                credit(name, role, "publication_issue", key, position, text or None)

            for position, article in enumerate(_articles(extra.get("contents") or [], rows)):
                article_key = f"{key}-{position + 1:02d}"
                attrs = {}
                start = next((r["page"] for r in article["rows"] if str(r.get("page") or "").isdigit()), None)
                if start and int(start) > 0:
                    attrs["start_page"] = int(start)
                articles.append(record(article_key, attrs, {"en": {"title": _title(article, by_name)}},
                                       {"issue": ref("publication_issue", key)}, position=position))
                order = 0
                for row in article["rows"]:
                    if row["name"] in by_name and (by_name[row["name"]], article_key) not in seen:
                        seen.add((by_name[row["name"]], article_key))
                        credit(row["name"], "author", "publication_article", article_key, order)
                        order += 1

    if unmatched:
        gaps.add(4, "credit-unmatched", "Credits with no listed contributor (bare surnames are not guessed): "
                 + "; ".join(sorted(unmatched)), len(unmatched))
    if skipped_roles:
        gaps.add(4, "credit-role-unknown", "Credits whose role the source could not read are not carried", skipped_roles)
    if cut:
        gaps.add(2, "credit-pages-cut", "Page lists longer than the credit's pages field are cut", cut)
    first = min((r["attributes"]["published_at"] for r in issues), default=stamp)
    index = next((p for f, p in site.pages.items() if f == "omphalina.html"), {})
    texts = {"title": index.get("name") or "Omphalina"}
    description = intro(site, rewrite) or index.get("description")
    if description:
        texts["description"] = description
    publication = record(IDENTIFIER, {"privacy": "public", "published_at": first}, {"en": texts},
                         {"community": ref("community", community_key)})
    files = {"records/publications.yml": ("publication", [publication]),
             "records/publication_volumes.yml": ("publication_volume", volumes),
             "records/publication_issues.yml": ("publication_issue", issues)}
    if articles:
        files["records/publication_articles.yml"] = ("publication_article", articles)
    if page_images:
        files["records/publication_issue_pages.yml"] = ("publication_issue_page", page_images)
    return files, authorships


def _read(site, rel):
    return (sitelib.read_yaml(site.root, rel) or {}) if os.path.exists(os.path.join(site.root, rel)) else {}
