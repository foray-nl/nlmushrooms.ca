#!/usr/bin/env ruby
# frozen_string_literal: true

# Rewrites the shared regions of each page from layout/partials/*.html.
#
# A page opts in by wrapping a region in marker comments (indentation of the opening marker is kept):
#
#   <!-- layout:nav -->
#   ...anything, replaced on every run...
#   <!-- /layout:nav -->
#
# Regions: head (shared <link>s), header, nav, footer, plus generated regions built from the page registry
# layout/site-nav.yml: meta (<title>, description, canonical, Open Graph and Twitter tags, JSON-LD graph), breadcrumb and section-nav; and the social region (layout/socials.yml; the header partial gets the same
# accounts through its {{social-links}} token); the omphalina-page (volume, issue and contributor pages), volumes regions (scripts/omphalina_pages.rb); and the forays and reports regions (layout/forays.yml: the Past Forays directory and the report list). Forays with their own page also get Event JSON-LD. Everything outside the markers is left alone.
# In the nav region the link to the page being written gets class="... active" and aria-current="page" (and so does its dropdown toggle).
#
#   ruby scripts/apply_layout.rb            rewrite every page that has markers
#   ruby scripts/apply_layout.rb --check    exit 1 and list pages that differ (CI drift check); writes nothing
#   ruby scripts/apply_layout.rb a.html     only the named pages
require 'yaml'
require 'cgi'
require 'digest'
require 'json'
require 'date'

module ApplyLayout
  ROOT = File.expand_path('..', __dir__)
  PARTIALS = File.join(ROOT, 'layout', 'partials')
  REGIONS = %w[head header nav].freeze
  GENERATED = %w[meta breadcrumb section-nav social forays reports omphalina-page volumes foray-page foray-records footer].freeze
  OMPHALINA = File.join(ROOT, 'layout', 'omphalina.yml')
  REDIRECTS = File.join(ROOT, '_redirects')
  FORAYS = File.join(ROOT, 'layout', 'forays.yml')
  SOCIALS = File.join(ROOT, 'layout', 'socials.yml')
  FOOTER = File.join(ROOT, 'layout', 'footer.yml')
  HIERARCHY = File.join(ROOT, 'layout', 'site-nav.yml')
  SHARE_SIZE = [1200, 630].freeze

  module_function

  def pages
    Dir.glob(File.join(ROOT, '**', '*.html')).reject { |f| f.sub("#{ROOT}/", '').start_with?('tmp/', 'vendor/', 'layout/') }.sort
  end

  def partial(name)
    File.read(File.join(PARTIALS, "#{name}.html"), encoding: 'UTF-8')
  end

  # Google Analytics, only where the build is given an ID. netlify.toml gives one to the live site alone, so deploy
  # previews, local builds and the committed pages send nothing.
  def analytics(id = ENV['GA_MEASUREMENT_ID'].to_s)
    return '' if id.empty?
    raise ArgumentError, "GA_MEASUREMENT_ID is not a Google Analytics ID: #{id.inspect}" unless id.match?(/\AG-[A-Z0-9]+\z/)

    <<~HTML
      <!-- Google tag (gtag.js) -->
      <script async src="https://www.googletagmanager.com/gtag/js?id=#{id}"></script>
      <script>
        window.dataLayer = window.dataLayer || [];
        function gtag(){dataLayer.push(arguments);}
        gtag('js', new Date());

        gtag('config', '#{id}');
      </script>
    HTML
  end

  # Local stylesheet and script URLs in the head get ?v=<content hash> so a browser or CDN holding an older copy
  # (Netlify serves assets with max-age=14400) fetches the new file as soon as the page's HTML changes.
  def version_assets(html)
    html.gsub(%r{(href|src)="(assets/[^"?]+\.(?:css|js))"}) do
      attr = Regexp.last_match(1)
      path = Regexp.last_match(2)
      %(#{attr}="#{path}?v=#{Digest::SHA256.file(File.join(ROOT, path)).hexdigest[0, 10]}")
    end
  end

  def hierarchy
    @hierarchy ||= YAML.safe_load_file(HIERARCHY)
  end

  def site = hierarchy['site']
  def registry = @registry ||= hierarchy['pages'] + omphalina_entries + contributor_entries + foray_entries

  # The address of a page relative to the site root: a folder's index.html is the folder itself. The home page is "/",
  # because Netlify rewrites a link to "index.html" to the current folder, even with <base href="/">.
  def page_href(page) = page == 'index.html' ? '/' : page.sub(%r{(?<=/)index\.html\z}, '')
  def page_key(path) = path.sub("#{ROOT}/", '')
  def entry(basename) = registry.find { |p| p['file'] == basename }
  def children(file) = registry.select { |p| p['parent'] == file }
  def segment(page) = page['title'] || page['name']

  # [home, ..., page] for a registered page, [] for any other file.
  def trail(basename)
    page = entry(basename)
    chain = []
    while page
      chain.unshift(page)
      page = entry(page['parent'].to_s)
    end
    chain
  end

  # The page whose children form the sub-nav this page shows (itself or its parent), or nil.
  def section_for(basename)
    page = entry(basename)
    return nil unless page
    return page if page['subnav']

    parent = entry(page['parent'].to_s)
    parent if parent && parent['subnav']
  end

  # "Contact Us | About Us | Foray Newfoundland and Labrador"; the home page is the site name alone.
  def page_title(basename)
    chain = trail(basename)
    return site['name'] if chain.size <= 1

    (chain.drop(1).reverse.map { |p| segment(p) } + [site['name']]).join(' | ')
  end

  def canonical_url(basename)
    basename == registry.first['file'] ? "#{site['url']}/" : "#{site['url']}/#{page_href(basename).gsub(' ', '%20')}"
  end

  # <title>, description, canonical link and BreadcrumbList JSON-LD for a registered page ('' for any other file).
  def meta(basename)
    page = entry(basename)
    return '' unless page

    out = +"<title>#{CGI.escapeHTML(page_title(basename))}</title>\n"
    out << %(<meta name="description" content="#{CGI.escapeHTML(page['description'])}">\n)
    out << %(<link rel="canonical" href="#{canonical_url(basename)}">\n)
    out << social_meta(page, basename)
    out << jsonld(basename)
    out
  end

  # Open Graph and Twitter card tags. Twitter falls back to the og:* values, so only the card type is needed.
  def social_meta(page, basename)
    image = page['image'] || site['image']
    alt = page['image_alt'] || site['image_alt']
    tags = [
      ['property', 'og:type', 'website'], ['property', 'og:site_name', site['name']],
      ['property', 'og:locale', site['locale']], ['property', 'og:title', page_title(basename)],
      ['property', 'og:description', page['description']], ['property', 'og:url', canonical_url(basename)],
      ['property', 'og:image', "#{site['url']}/#{image}"], ['property', 'og:image:width', SHARE_SIZE[0].to_s],
      ['property', 'og:image:height', SHARE_SIZE[1].to_s], ['property', 'og:image:alt', alt],
      ['name', 'twitter:card', 'summary_large_image']
    ]
    tags.map { |attr, key, value| %(<meta #{attr}="#{key}" content="#{CGI.escapeHTML(value)}">\n) }.join
  end

  # One JSON-LD @graph per page: Organization, WebSite, the page itself (AboutPage, ContactPage, ... via the registry's
  # `schema_type`, default WebPage) and, below the home page, its BreadcrumbList. Nodes reference each other by @id.
  def jsonld(basename)
    graph = [organization, website, webpage(basename)]
    crumbs = breadcrumb_list(basename)
    graph << crumbs if crumbs
    ev = event(basename)
    graph << ev if ev
    data = { '@context' => 'https://schema.org', '@graph' => graph }
    %(<script type="application/ld+json">\n#{JSON.pretty_generate(data).gsub('</', '<\\/')}\n</script>\n)
  end

  def org_id = "#{site['url']}/#organization"
  def website_id = "#{site['url']}/#website"

  def organization
    org = site['organization']
    {
      '@type' => 'Organization', '@id' => org_id, 'name' => site['name'], 'legalName' => org['legal_name'],
      'url' => "#{site['url']}/", 'logo' => "#{site['url']}/#{org['logo']}", 'email' => org['email'],
      'telephone' => org['telephone'],
      'address' => { '@type' => 'PostalAddress', 'addressLocality' => org['locality'], 'addressRegion' => org['region'],
                     'addressCountry' => org['country'] },
      'sameAs' => socials.map { |a| a['url'] }
    }
  end

  def website
    { '@type' => 'WebSite', '@id' => website_id, 'url' => "#{site['url']}/", 'name' => site['name'],
      'inLanguage' => 'en-CA', 'publisher' => { '@id' => org_id } }
  end

  def webpage(basename)
    page = entry(basename)
    url = canonical_url(basename)
    node = {
      '@type' => page['schema_type'] || 'WebPage', '@id' => "#{url}#webpage", 'url' => url,
      'name' => trail(basename).size > 1 ? segment(page) : site['name'], 'description' => page['description'], 'inLanguage' => 'en-CA',
      'isPartOf' => { '@id' => website_id }, 'about' => { '@id' => org_id }
    }
    node['breadcrumb'] = { '@id' => "#{url}#breadcrumb" } if trail(basename).size > 1
    vol, issue = omphalina_index[basename]
    if issue
      node['mainEntity'] = { '@type' => 'PublicationIssue', 'issueNumber' => issue['issue'].to_s, 'datePublished' => issue['date'], 'image' => "#{site['url']}/#{issue_cover(vol['volume'], issue['issue'])}",
                             'isPartOf' => { '@type' => 'PublicationVolume', 'volumeNumber' => vol['volume'].to_s, 'isPartOf' => { '@type' => 'Periodical', 'name' => 'Omphalina', 'publisher' => { '@id' => org_id } } } }.compact
    elsif vol
      node['mainEntity'] = { '@type' => 'PublicationVolume', 'volumeNumber' => vol['volume'].to_s, 'datePublished' => vol['year'].to_s,
                             'name' => "Omphalina #{volume_label(vol)}", 'isPartOf' => { '@type' => 'Periodical', 'name' => 'Omphalina', 'publisher' => { '@id' => org_id } } }
    end
    node
  end

  def breadcrumb_list(basename)
    chain = trail(basename)
    return nil if chain.size <= 1

    { '@type' => 'BreadcrumbList', '@id' => "#{canonical_url(basename)}#breadcrumb",
      'itemListElement' => chain.each_with_index.map do |p, i|
        { '@type' => 'ListItem', 'position' => i + 1, 'name' => p['name'], 'item' => canonical_url(p['file']) }
      end }
  end

  def forays
    @forays ||= YAML.safe_load_file(FORAYS, permitted_classes: [Date]).sort_by { |f| -f['year'] }
  end

  def foray_for(basename) = forays.find { |f| foray_file(f) == basename }
  def long_date(date) = date.strftime('%B %-d, %Y')

  # "October 2-4, 2026", "September 29 to October 1, 2023", "From September 10, 2010" or nil when no date is known.
  def date_text(foray)
    from = foray['start']
    to = foray['end']
    return nil unless from
    return "From #{long_date(from)}" unless to
    return long_date(from) if from == to
    return "#{from.strftime('%B %-d')}-#{to.strftime('%-d, %Y')}" if from.month == to.month

    "#{from.strftime('%B %-d')} to #{to.strftime('%B %-d, %Y')}"
  end

  def date_attr(foray)
    return nil unless foray['start']

    foray['end'] && foray['end'] != foray['start'] ? "#{foray['start']}/#{foray['end']}" : foray['start'].to_s
  end

  def report_online?(foray) = foray['report'] && File.exist?(File.join(ROOT, foray['report']))

  # The Omphalina issue a report is, as [volume, issue] catalogue entries, or nil for a standalone report.
  def report_issue(foray) = omphalina_issues.find { |_, i| i['pdf'] == foray['report'] }

  # A report published as an issue leads to that issue's page, whose reader opens at the report's first page.
  def report_href(foray)
    vol, issue = report_issue(foray)
    return pdf_href(foray['report']) unless issue

    anchor = "#page-#{foray['report_page']}" if foray['report_page']
    "#{page_href(issue_page(vol['volume'], issue['issue']))}#{anchor}"
  end

  def report_label(foray)
    vol, issue = report_issue(foray)
    issue ? "Report (Omphalina Volume #{vol['volume']}, No. #{issue['issue']})" : 'Report (PDF)'
  end

  DEFAULT_CARD = { 'file' => 'default', 'alt' => 'Foray Newfoundland and Labrador logo: a chanterelle mushroom beside the words Foray Newfoundland and Labrador' }.freeze
  STATUS_TEXT = { 'cancelled' => 'In-person foray cancelled', 'not_held' => 'Not held' }.freeze

  # [file stem, alt] of a foray's card image; the default banner card when it has no art.
  def card_image(foray)
    year = foray['report_image_year'] || foray['year']
    source = forays.find { |f| f['year'] == year }
    return [DEFAULT_CARD['file'], DEFAULT_CARD['alt']] unless source['art'] && File.exist?(File.join(ROOT, 'images', 'forays', "#{year}.jpg"))

    [year.to_s, source['art_alt'].to_s]
  end

  def pdf_href(path) = CGI.escapeHTML(path).gsub(' ', '%20')

  # Past Forays directory: one card per foray, newest first, with poster or report cover, dates, place and links.
  def foray_directory
    cards = forays.map do |f|
      img, alt = card_image(f.merge('report_image_year' => nil))
      out = +%(  <li class="foray-card" id="foray-#{f['year']}">\n)
      out << %(    <img src="images/forays/#{img}.jpg" alt="#{CGI.escapeHTML(alt)}" width="420" height="544" decoding="async">\n)
      out << %(    <div class="foray-card-body">\n)
      title = CGI.escapeHTML(f['name'])
      title = %(<a href="#{foray_file(f)}">#{title}</a>) if foray_file(f)
      out << %(      <h3>#{title}</h3>\n)
      out << %(      <p class="foray-status">#{STATUS_TEXT[f['status']]}</p>\n) if STATUS_TEXT[f['status']]
      place = [f['venue'], f['area']].compact.join(', ')
      out << %(      <p class="foray-place">#{CGI.escapeHTML(place)}</p>\n) unless place.empty?
      dates = date_text(f)
      out << %(      <p class="foray-dates"><time datetime="#{date_attr(f)}">#{dates}</time></p>\n) if dates
      out << %(      <p>#{CGI.escapeHTML(f['blurb'])}</p>\n) if f['blurb']
      if f['report'] && report_online?(f)
        out << %(      <p class="foray-links"><a href="#{report_href(f)}">#{report_label(f)}</a></p>\n)
      elsif f['report']
        out << %(      <p class="foray-links">Report not currently online</p>\n)
      end
      out << %(    </div>\n  </li>\n)
    end
    %(<ul class="foray-directory">\n#{cards.join}</ul>\n)
  end

  # Every foray report available for download, newest first, as media cards: text left, report cover right.
  def report_list
    rows = forays.select { |f| f['report'] }.map do |f|
      img, alt = card_image(f)
      place = [f['venue'], f['area']].compact.join(', ')
      link = if report_online?(f)
               %(<a class="stretched-link" href="#{report_href(f)}">#{report_label(f)}</a>)
             else
               'Not currently online'
             end
      out = +%(  <li class="media-card">\n    <div class="media-card-body">\n)
      out << %(      <h3>#{f['year']}</h3>\n)
      out << %(      <p>#{CGI.escapeHTML(place)}</p>\n) unless place.empty?
      out << %(      <p class="media-card-link">#{link}</p>\n    </div>\n)
      out << %(    <img class="media-card-img" src="images/forays/#{img}.jpg" alt="#{CGI.escapeHTML(alt)}" width="420" height="544" decoding="async">\n  </li>\n)
    end
    %(<ul class="report-list">\n#{rows.join}</ul>\n)
  end

  # schema.org Event for a foray that has its own page.
  def event(basename)
    f = foray_for(basename)
    return nil unless f && f['start'] && f['end']

    url = canonical_url(basename)
    page = entry(basename)
    node = {
      '@type' => 'Event', '@id' => "#{url}#event", 'name' => "#{f['name']}: #{site['name']}",
      'startDate' => f['start'].to_s, 'endDate' => f['end'].to_s,
      'eventStatus' => "https://schema.org/#{f['status'] == 'cancelled' ? 'EventCancelled' : 'EventScheduled'}",
      'eventAttendanceMode' => 'https://schema.org/OfflineEventAttendanceMode',
      'description' => page['description'], 'image' => "#{site['url']}/#{page['image'] || site['image']}",
      'organizer' => { '@id' => org_id }, 'url' => url
    }
    node['location'] = { '@type' => 'Place', 'name' => f['venue'] || f['area'],
                         'address' => { '@type' => 'PostalAddress', 'addressRegion' => 'NL', 'addressCountry' => 'CA' } }
    node
  end

  def socials
    @socials ||= YAML.safe_load_file(SOCIALS)
  end

  # Header variant: icon-only links with a Bootstrap tooltip ("Platform: handle") and a full accessible name.
  # List variant (Contacts page): icon plus visible platform and handle, so no tooltip is needed.
  def social_links(variant)
    if %i[header nav].include?(variant)
      css = variant == :nav ? 'social-links nav-social' : 'social-links'
      items = socials.map do |a|
        label = "#{a['platform']}: #{CGI.escapeHTML(a['handle'])}"
        %(    <li><a class="social-link" href="#{a['url']}" target="_blank" rel="noopener noreferrer" data-bs-toggle="tooltip" data-bs-placement="bottom" title="#{label}" aria-label="#{label} (opens in a new tab)"><i class="fa-brands #{a['icon']}" aria-hidden="true"></i></a></li>\n)
      end
      %(<nav class="#{css}" aria-label="Foray NL on social media">\n  <ul>\n#{items.join}  </ul>\n</nav>\n)
    else
      items = socials.map do |a|
        %(  <li><a href="#{a['url']}" target="_blank" rel="noopener noreferrer"><i class="fa-brands #{a['icon']}" aria-hidden="true"></i> <span class="social-platform">#{a['platform']}</span> <span class="social-handle">#{CGI.escapeHTML(a['handle'])}</span><span class="visually-hidden"> (opens in a new tab)</span></a></li>\n)
      end
      %(<ul class="social-list">\n#{items.join}</ul>\n)
    end
  end

  def footer_config = @footer_config ||= YAML.safe_load_file(FOOTER)

  def footer_links(files, indent)
    files.map do |file|
      page = entry(file) or raise "layout/footer.yml names #{file}, which is not in layout/site-nav.yml"
      %(#{indent}<li><a href="#{file}">#{CGI.escapeHTML(page['name'])}</a></li>\n)
    end.join
  end

  # The most recent foray that is not cancelled. It is written hidden with its dates; assets/scripts/site.js shows it
  # only while the foray is ongoing or still ahead, so the footer never advertises a foray that has passed and the
  # generated HTML does not depend on today's date.
  def footer_next_foray
    foray = forays.find { |f| f['start'] && !f['status'] }
    return '' unless foray

    place = [foray['venue'], foray['area']].compact.join(', ')
    name = CGI.escapeHTML(foray['name'])
    label = foray['page'] ? %(<a href="#{foray['page']}">#{name}</a>) : name
    detail = [date_text(foray), place].reject { |t| t.nil? || t.empty? }.map { |t| CGI.escapeHTML(t) }.join(', ')
    %(  <p class="footer-next-foray" data-start="#{foray['start']}" data-end="#{foray['end'] || foray['start']}" hidden><strong>Next foray:</strong> #{label}, #{detail}</p>\n)
  end

  def footer(basename)
    cfg = footer_config
    social = socials.map do |a|
      %(        <li><a href="#{a['url']}" target="_blank" rel="noopener noreferrer"><i class="fa-brands #{a['icon']}" aria-hidden="true"></i> #{a['platform']}<span class="visually-hidden"> (opens in a new tab)</span></a></li>\n)
    end.join
    # The 404 page resolves links from the site root (<base href="/">), where "#page-top" would leave the page.
    anchor = basename.include?('/') ? "#{page_href(basename)}#page-top" : '#page-top'
    top = basename == '404.html' ? '' : %(      <li><a href="#{anchor}">Back to top</a></li>\n)
    [
      %(<footer class="site-footer">\n),
      %(  <div class="footer-inner">\n),
      %(    <div class="footer-brand">\n),
      %(      <img src="android-chrome-192x192.png" alt="" width="56" height="56">\n),
      %(      <p class="footer-name">Foray Newfoundland and Labrador</p>\n),
      %(      <p>#{CGI.escapeHTML(cfg['tagline'])}</p>\n),
      %(      <ul class="footer-social" aria-label="Foray NL on social media">\n#{social}      </ul>\n),
      %(    </div>\n),
      %(    <nav class="footer-col" aria-labelledby="footer-explore">\n      <h2 id="footer-explore">Explore</h2>\n      <ul>\n#{footer_links(cfg['explore'], '        ')}      </ul>\n    </nav>\n),
      %(    <nav class="footer-col" aria-labelledby="footer-involved">\n      <h2 id="footer-involved">Get involved</h2>\n      <ul>\n#{footer_links(cfg['involved'], '        ')}      </ul>\n    </nav>\n),
      %(  </div>\n),
      footer_next_foray,
      %(  <div class="footer-bar">\n),
      %(    <p>&copy; 2003 to present Foray Newfoundland and Labrador, a not-for-profit organization.</p>\n),
      %(    <ul>\n#{footer_links(cfg['legal'], '      ')}#{top}    </ul>\n),
      %(  </div>\n),
      %(</footer>\n)
    ].join
  end

  def breadcrumb(basename)
    chain = trail(basename)
    return '' if chain.size <= 1

    items = chain.each_with_index.map do |page, i|
      if i == chain.size - 1
        %(    <li class="breadcrumb-item active" aria-current="page">#{CGI.escapeHTML(page['name'])}</li>\n)
      else
        %(    <li class="breadcrumb-item"><a href="#{page_href(page['file'])}">#{CGI.escapeHTML(page['name'])}</a></li>\n)
      end
    end
    %(<nav class="page-breadcrumb" aria-label="breadcrumb">\n  <ol class="breadcrumb">\n#{items.join}  </ol>\n</nav>\n)
  end

  # Horizontal sub-nav shown between the main nav and the page: the section title (links to its overview) and children.
  def section_nav(basename)
    sec = section_for(basename)
    return '' unless sec

    title_cls = sec['file'] == basename ? 'subnav-title active' : 'subnav-title'
    title_cur = sec['file'] == basename ? ' aria-current="page"' : ''
    items = children(sec['file']).reject { |c| c['subnav_hidden'] }.map do |c|
      active = c['file'] == basename
      cls = active ? 'nav-link active' : 'nav-link'
      cur = active ? ' aria-current="page"' : ''
      %(    <li class="nav-item"><a class="#{cls}"#{cur} href="#{c['file']}">#{CGI.escapeHTML(c['name'])}</a></li>\n)
    end
    label = CGI.escapeHTML(sec['name'])
    %(<nav class="subnav" aria-label="#{label} section">\n  <a class="#{title_cls}"#{title_cur} href="#{sec['file']}">#{label}</a>\n  <ul class="nav">\n#{items.join}  </ul>\n</nav>\n)
  end

  def render(source, page_path)
    basename = page_key(page_path)
    source = render_generated(source, basename)
    # Page-level scripts outside the head partial (e.g. the 404 page's) are versioned too; assets/scripts is immutable.
    source = source.gsub(%r{<script[^>]*src="assets/scripts/[^"]+"[^>]*>}) { |tag| version_assets(tag) }
    point_to_current_issue(fill_regions(source, basename))
  end

  # Links marked data-current-issue always lead to the newest issue's page.
  def point_to_current_issue(source)
    source.gsub(/(<a [^>]*?href=")[^"]*("[^>]*? data-current-issue>)/) { "#{Regexp.last_match(1)}#{current_issue_href}#{Regexp.last_match(2)}" }
  end

  # Netlify's _redirects file: the old Current Issue address goes to the newest issue. 302, because the target moves.
  def redirects
    "# Written by scripts/apply_layout.rb; do not edit.\n" +
      %w[/current_issue.html /current_issue].map { |from| "#{from} /#{current_issue_href} 302\n" }.join
  end

  def fill_regions(source, basename)
    REGIONS.reduce(source) do |text, name|
      text.gsub(region_pattern(name)) do
        indent = Regexp.last_match(1)
        body = partial(name)
        body = body.gsub('{{social-links}}') { social_links(:header).lines.map { |l| "  #{l}" }.join.lstrip } if name == 'header'
        body = body.gsub('{{social-links-nav}}') { social_links(:nav).lines.map { |l| "  #{l}" }.join.lstrip } if name == 'nav'
        if name == 'nav'
          menu = omphalina_menu.lines.map { |l| "          #{l}" }.join.lstrip
          active = omphalina_index[basename] ? page_href(volume_page(omphalina_index[basename][0]['volume'])) : page_href(basename)
          active = page_href(CONTRIBUTORS_INDEX) if basename.start_with?('contributors/')
          body = mark_active(body.gsub('{{omphalina-volumes}}') { menu }, active)
        end
        body = version_assets(body.sub("{{analytics}}\n") { analytics }) if name == 'head'
        lines = body.lines.map { |l| l.strip.empty? ? l : "#{indent}#{l}" }.join
        "#{indent}<!-- layout:#{name} -->\n#{lines}#{indent}<!-- /layout:#{name} -->\n"
      end
    end
  end

  def render_generated(source, basename)
    GENERATED.reduce(source) do |text, name|
      text.gsub(region_pattern(name)) do
        indent = Regexp.last_match(1)
        body = { 'meta' => meta(basename), 'breadcrumb' => breadcrumb(basename), 'section-nav' => section_nav(basename), 'social' => social_links(:list), 'forays' => foray_directory, 'reports' => report_list, 'omphalina-page' => omphalina_page(basename), 'volumes' => volume_list, 'foray-page' => foray_page(basename), 'foray-records' => foray_records(basename), 'footer' => footer(basename) }.fetch(name)
        lines = body.lines.map { |l| "#{indent}#{l}" }.join
        "#{indent}<!-- layout:#{name} -->\n#{lines}#{indent}<!-- /layout:#{name} -->\n"
      end
    end
  end

  def region_pattern(name)
    /^([ \t]*)<!-- layout:#{name} -->\n.*?^\1<!-- \/layout:#{name} -->\n/m
  end

  # Marks the link to the page being written, and the dropdown toggle that contains it.
  def mark_active(nav, basename)
    name = Regexp.escape(basename)
    nav = nav.gsub(/<a class="(nav-link|dropdown-item)" href="#{name}"/) do
      %(<a class="#{Regexp.last_match(1)} active" aria-current="page" href="#{basename}")
    end
    nav.gsub(%r{<li class="nav-item dropdown">.*?</ul>\s*</li>}m) do |block|
      block.include?('dropdown-item active') ? block.sub('class="nav-link dropdown-toggle"', 'class="nav-link dropdown-toggle active"') : block
    end
  end

  def run(argv)
    check = argv.delete('--check')
    created = argv.empty? && !check ? create_omphalina_pages : []
    remove_stale_contributor_pages if argv.empty? && !check
    files = argv.empty? ? pages : argv.map { |f| File.expand_path(f) }
    drifted = check ? generated_pages.reject { |page| File.exist?(File.join(ROOT, page)) } + stale_contributor_pages : created.map { |p| page_key(p) }
    files.each do |file|
      source = File.read(file, encoding: 'UTF-8')
      next unless source.include?('<!-- layout:')

      output = render(source, file)
      next if output == source

      drifted << file.sub("#{ROOT}/", '')
      File.write(file, output) unless check
    end
    if argv.empty? && (!File.exist?(REDIRECTS) || File.read(REDIRECTS, encoding: 'UTF-8') != redirects)
      drifted << '_redirects'
      File.write(REDIRECTS, redirects) unless check
    end
    report(drifted.uniq, check)
  end

  def report(drifted, check)
    if check
      warn "Layout drift (run ruby scripts/apply_layout.rb): #{drifted.join(', ')}" unless drifted.empty?
      return drifted.empty? ? 0 : 1
    end
    puts drifted.empty? ? 'Layout up to date.' : "Updated: #{drifted.join(', ')}"
    0
  end
end

require_relative 'omphalina_pages'
require_relative 'omphalina_contributor_pages'
require_relative 'foray_pages'

exit(ApplyLayout.run(ARGV)) if $PROGRAM_NAME == __FILE__
