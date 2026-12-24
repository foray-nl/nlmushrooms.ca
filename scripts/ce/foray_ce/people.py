"""Person and authorship records from the contributor data.

Privacy rules, failing closed: a person not explicitly `listed: true` gets no record at all; bio is carried only
where the data already records it (with permission); no emails or accounts.
"""
import os

from . import site as sitelib

ROLES = {"author": "author", "editor": "editor", "photograph": "photographer", "art": "artist",
         "cover": "cover_artist"}


def build(site, record, ref, gaps):
    """Return (person records, authorship records)."""
    if not os.path.exists(os.path.join(site.root, "layout/contributors.yml")):
        return [], []
    people = sitelib.read_yaml(site.root, "layout/contributors.yml") or []
    credits = sitelib.read_yaml(site.root, "layout/contributor-credits.yml") or {}
    persons, by_name = [], {}
    for person in people:
        if person.get("listed") is not True:
            continue
        fields = {"name": person["name"]}
        if person.get("bio"):
            fields["description"] = person["bio"]
        persons.append(record(person["slug"], {"privacy": "public"}, {"en": fields}))
        for name in [person["name"], *(person.get("aliases") or [])]:
            by_name[name] = person["slug"]
        if person.get("website"):
            gaps.add(2, "person-website", "Person website has no registered seed type; not carried")
    unlisted = {n for p in people if p.get("listed") is not True for n in [p["name"], *(p.get("aliases") or [])]}
    authorships, seen, order, unmatched = [], set(), {}, set()
    for issue, rows in credits.items():
        volume, number = str(issue).split("-", 1)
        file = f"omphalina/volume-{volume}/issue-{number}.html"
        for row in rows:
            name, role = row.get("name"), ROLES.get(row.get("role"))
            if not name or not role or name in unlisted:
                continue
            if file not in site.pages or name not in by_name:
                unmatched.add(f"{name} ({issue})")
                continue
            key = f"{by_name[name]}/{volume}-{number}/{role}"
            if key in seen:
                continue
            seen.add(key)
            order[file] = order.get(file, -1) + 1
            authorships.append(record(key, {"role": role, "contribution_type": "content"},
                                      refs={"author": ref("person", by_name[name]),
                                            "authorable": ref("page", site.path(file))},
                                      position=order[file]))
    if unmatched:
        gaps.add(4, "credit-unmatched", "Credits with no listed contributor or issue page (bare surnames are not "
                 "guessed): " + "; ".join(sorted(unmatched)), len(unmatched))
    gaps.add(2, "authorship-work-title", "Authorship has no article title or page; they stay in the page bodies "
             "until the publication model")
    return persons, authorships
