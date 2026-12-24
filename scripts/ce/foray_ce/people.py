"""Person and authorship records from the contributor data.

Privacy rules, failing closed: a person not explicitly `listed: true` gets no record at all; bio is carried only
where the data already records it (with permission); no emails or accounts.
"""
import os

from . import site as sitelib


def build(site, record, gaps):
    """Return (person records, {name or alias: slug}, names of people who are not listed)."""
    if not os.path.exists(os.path.join(site.root, "layout/contributors.yml")):
        return [], {}, set()
    people = sitelib.read_yaml(site.root, "layout/contributors.yml") or []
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
    return persons, by_name, unlisted
