# nlmushrooms.ca

Static website for the Newfoundland and Labrador Mycological Society.

## Repository Layout
- `index.html` and other `*.html` files: static pages for the site.
- `images/`, `articles/`, `foray_reports/`, `species_lists/`, `science/`: content directories referenced by the pages.
- `sitemap.rb`: script to generate `sitemap.xml` (HTML pages and PDFs, canonical URLs).
- `spec/`: RSpec tests for basic navigation and membership pages.

## Serving Locally
Use Ruby's built‑in web server to view the site:

```bash
ruby -run -e httpd . -p 8000
```

Then open <http://localhost:8000/> in a browser.

## Building
Netlify runs `scripts/build.sh` on every push and deploy preview. It fills the shared layout regions and writes
`sitemap.xml`, so there is no need to build before committing. Copies of the generated output in the repository may
be out of date. To preview or test locally:

```bash
bundle install
bundle exec bash scripts/build.sh
```

Google Analytics is added to the live site only. `netlify.toml` sets `GA_MEASUREMENT_ID` for the production build, so
deploy previews, local builds and the committed pages have no tracking tag. Do not set it when building by hand.

## Analytics events
Besides what Google Analytics measures by itself (page views, downloads, outbound clicks), `assets/scripts/site.js`
sends these on the live site. Keep this table and the script in step.

| Event | When | Details |
|---|---|---|
| `reader_open` | The on-page PDF reader is opened (on phones, followed) | `issue_id`, `reader_source` (`button`, `link_to_page`, `contribution`) |
| `contribution_view` | A contribution link in an issue's Contributors tab | `issue_id`, `reader_page` |
| `tab_view` | A tab is shown on an issue or contributor page | `tab_name` |
| `email_click` | An email link, without the address | none |

## Running Tests
Build first, then run the RSpec suite (CI does the same):

```bash
bundle exec bash scripts/build.sh
bundle exec rspec
```

## Before/after screenshots and accessibility (axe-core)
`spec/visual/pages_spec.rb` captures every HTML page (desktop 1440 px and mobile 430 px with viewport emulation, full page) and runs axe-core. It needs Chrome (Selenium Manager fetches it) and is opt-in:

```bash
git worktree add --detach tmp/baseline $(grep commit spec/baseline.yml | cut -d' ' -f2)   # once; add GIT_LFS_SKIP_SMUDGE=1 to skip PDFs
RUN_VISUAL=1 SITE_ROOT=tmp/baseline CAPTURE_LABEL=before bundle exec rspec spec/visual/pages_spec.rb
RUN_VISUAL=1 bundle exec rspec spec/visual/pages_spec.rb      # after, from the working tree
ruby scripts/compare_visual.rb   # tmp/visual/compare/index.html and tmp/visual/axe-summary.md
```
Output lives in `tmp/` (gitignored). Google Analytics and web fonts are blocked during capture so runs are repeatable.

## Missing files manifest
`manifests/missing-files.yml` lists files that pages reference but the repository does not contain (to be located and uploaded, or decided on link by link). `spec/missing_files_spec.rb` fails when a page references a missing path that is not listed, or when an entry's status is out of date. `ruby scripts/missing_files_report.rb` prints what still needs to be located. PDFs go in through Git LFS.

## Contributing
1. Create a feature branch.
2. Make your changes. Edit `layout/` sources, never the inside of a marked region.
3. Build and run the tests (see above).
4. Open a pull request and check its Netlify deploy preview.

## Deployment
Netlify builds and publishes every push to `main`. CI does not block publishing, so merge only when it is green.
A failed build leaves the previous deploy live. To roll back, publish an earlier deploy in Netlify (Deploys,
"Publish deploy") or revert the commit.

## Foray pages
`layout/forays.yml` lists every foray with its dates, place, report and species lists. The build makes
`foray_<year>.html` for each year without a hand-written page, and fills the "Foray records" block on the hand-written
ones. Add a report or species list there, not in the pages.

## Shared layout (header, nav, footer)

The shared regions live in `layout/partials/` (`head`, `header`, `nav`, `footer`). A page opts in by wrapping a
region in marker comments:

```html
<!-- layout:nav -->
<!-- /layout:nav -->
```

`ruby scripts/apply_layout.rb` fills every marked region from the partial (the nav link for the page itself gets
`class="active"`). Netlify runs it at build time (see Building). Edit the partial, never the marked region in a
page. The output is plain static HTML. Currently `foray_2025.html` and `foray_2026.html` use it; the legacy
pages adopt it as they are converted.

### Nav and Bootstrap

The nav partial uses the same Bootstrap 5 markup as the Community Engine gem (`navbar navbar-expand-lg navbar-dark`,
a `navbar-toggler`, and a `collapse navbar-collapse` list), so it collapses behind a toggler below 992 px and the
partial can move into a CE host app unchanged. Only the navbar, nav-link and collapse rules are vendored (full
Bootstrap would restyle every page), plus the unmodified JS bundle, all self-hosted in `assets/vendor/bootstrap/`.
`ruby scripts/vendor_bootstrap_nav.rb [VERSION]` regenerates them; site colours and spacing live in
`assets/styles/site.css`. `RUN_VISUAL=1 bundle exec rspec spec/visual/nav_spec.rb` checks the toggle and that nothing
scrolls sideways at 430, 992, 1200 and 1440 px.

### Page registry, titles and metadata
`layout/site-nav.yml` lists every converted page with its name, parent, description and optional own-title segment. From it `apply_layout.rb` generates, inside `<!-- layout:meta -->`, the `<title>` (`Contact Us | About Us | Foray Newfoundland and Labrador`: the page, each parent nearest first, then the site), the description, the canonical apex URL, Open Graph/Twitter tags and one JSON-LD `@graph` (Organization, WebSite, the page as WebPage/AboutPage/ContactPage via `schema_type`, and its BreadcrumbList), and it generates the visible breadcrumb (`<!-- layout:breadcrumb -->`) and sub-nav from the same entries, so they cannot disagree. A new converted page needs: a registry entry, the `meta` and `breadcrumb` markers, then `ruby scripts/apply_layout.rb`. The layout spec fails a converted page that is missing from the registry, has no description, or has a hand-written title.

### Social icons
Accounts live in `layout/socials.yml`; `apply_layout.rb` renders them as tooltipped icon links in the header (`{{social-links}}` in the header partial) and as an icon-plus-text list wherever a page has a `<!-- layout:social -->` region (Contacts). Icons are the Font Awesome Free brand glyphs, subset to the three in use (`assets/vendor/fontawesome/`, same `fa-brands fa-<name>` classes as Community Engine). To add a platform: add the glyph to the subset (`pyftsubset fa-brands-400.woff2 --unicodes=U+f09a,U+f16d,U+f16e,<new> --flavor=woff2 --output-file=assets/vendor/fontawesome/fa-brands-subset.woff2`), add its class to `fontawesome-social.css`, then add the account. Tooltips are Bootstrap's, started by `assets/scripts/site.js`; each link also has an `aria-label` ("Platform: handle (opens in a new tab)").

### Cache busting
`apply_layout.rb` appends `?v=<first 10 hex of the file's SHA-256>` to the local stylesheet and script URLs in the shared head, so a changed file is a new URL. `netlify.toml` caches those paths for a year (`immutable`), revalidates HTML on every load, and sets `no-cache` on unversioned static files. The build refreshes these digests after any CSS or JS edit. Netlify also sends an ETag on every response.

### Before/after tables in PR bodies

Every PR that changes how a page looks shows the page before and after, desktop and mobile. After capturing
(see the harness section), `ruby scripts/pr_screenshots.rb stage --name <pr-name> --pages a,b --before <dir>
--after <dir>` copies the PNGs into `docs/screenshots/<pr-name>/` (never served by Netlify), and
`ruby scripts/pr_screenshots.rb table --name <pr-name> --sha <commit>` prints the markdown table with URLs pinned
to that commit, so the images survive branch deletion. A `--before` directory already under `docs/screenshots/`
(for example the committed baseline) is referenced in place.

## Omphalina contributors

`scripts/omphalina_contributors.rb` reads each issue's contents list and PDF and records who wrote, photographed,
drew or edited what, with the page where it can be found. `scripts/build.sh` turns its two files into the contributor
pages (`scripts/omphalina_contributor_pages.rb`), so after editing the people file you only need to build.

* `layout/contributors.yml`: the people. Edit it freely; the script only adds people it has not seen.
* `layout/contributor-names.yml`: who a name such as "Voitk" means in particular issues. Edit it by hand, then run
  the script. A spelling that always means the same person goes in that person's `aliases` instead.
* `layout/contributor-credits.yml`: one row per contribution. Generated.
* `images/omphalina/pages/`: a small picture of each credited page. Generated and committed.
* `manifests/contributors-review.md`: names that need a person to decide. Generated, not served by the site.

Photo and art credits are read from captions, so some will be missed or misread. The monthly sync runs the script
after it adds an issue.

### Page addresses

| Address | Page |
|---|---|
| `/contributors/` | Everyone, A to Z |
| `/contributors/<name>/` | One person: their details, then their contributions in Bootstrap tabs |

The tabs are Articles, Photographs (including covers), Artwork and Editing, each grouped by volume. A person has only
the tabs that apply to them. `#articles`, `#photographs`, `#artwork` and `#editing` open a given tab, so each can be
linked to without a page of its own. Without JavaScript the four lists are shown one after another.

Each issue page has the same kind of tabs: Overview, and Contributors (`#contributors`), which lists who did what page
by page. A page number there turns the reader on that page to it.

* `<name>` is the person's `slug`: given and family name in plain letters, such as `/contributors/andrus-voitk/`.
  Two people with the same name get `-2`. A published address does not change; if a name must be corrected, the old
  address redirects to the new one.
* People with `listed: false` have no page.
* Optional `bio` and `website` fields in the people file are shown on the person's page. Add them only with their
  permission.
* Contributions link to the issue page, with the page of the PDF as an anchor:
  `/omphalina/volume-14/issue-2.html#page-7` opens the reader there. No PDF or issue address changes.

## Omphalina issues

`layout/omphalina.yml` lists every issue. Each issue's editor, contents list, page count and PDF size are in
`layout/omphalina-details.yml`; edit that file to correct them. The build makes everything else from those two files
(`scripts/omphalina_pages.rb`): a page per volume (`/omphalina/volume-17/`) and per issue
(`/omphalina/volume-17/issue-1.html`), the Current Issue links and redirect, the menu, and the sitemap. Do not edit generated pages.

Issue PDFs live beside their volume as `omphalina/volume-N/omphalina-volume-N-issue-M-month-year.pdf`, with covers in
`images/omphalina/covers/`. The old `/omphalina_YEAR.html` and `/omphaline/` addresses redirect from `netlify.toml`;
keep those rules. If you rename a PDF, add a redirect from its old address.

"Read online" on an issue page opens Mozilla's PDF.js viewer, vendored in `assets/vendor/pdfjs-*/` by
`scripts/vendor_pdfjs.sh` (see the script to upgrade it). It loads only the pages being read.

The "Omphalina sync" workflow checks Memorial University's archive on the 1st of each month. For a new issue it opens a
pull request: check the issue page and cover in the Netlify preview, then merge to publish. A failed run opens a GitHub
issue. Run it any time from the Actions tab, or locally with `ruby scripts/omphalina_sync.rb` (add `--apply` to download).

GitHub switches off schedules in public repositories after 60 days without activity; if that happens, re-enable the
workflow in the Actions tab.

## Past Forays directory

`layout/forays.yml` lists every foray (year, venue, area, dates, status, report PDF, card art). `scripts/apply_layout.rb` turns it into the card directory on `past_forays.html` (newest first), the report list on `foray_reports_all.html` and Event JSON-LD on any foray with its own `page`. Card images in `images/forays/` are built by `python3 scripts/foray_card_images.py [year ...]` from the `art` source of each entry. `note` fields are for reviewers and are never rendered. `/foray_reports(.html)` redirects (301) to `/past_forays.html`.
