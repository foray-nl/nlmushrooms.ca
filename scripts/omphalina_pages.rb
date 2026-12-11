# frozen_string_literal: true

# Omphalina's volume and issue pages, built from layout/omphalina.yml and layout/omphalina-details.yml.
# Pages live at omphalina/volume-N/ (index.html) and omphalina/volume-N/issue-M.html. They are registered here rather
# than in layout/site-nav.yml, and missing files are created from layout/templates/omphalina-page.html.
require 'cgi'
require 'date'
require 'fileutils'
require 'yaml'

module ApplyLayout
  OMPHALINA_DETAILS = File.join(ROOT, 'layout', 'omphalina-details.yml')
  OMPHALINA_TEMPLATE = File.join(ROOT, 'layout', 'templates', 'omphalina-page.html')
  # Folder made by scripts/vendor_pdfjs.sh.
  PDF_READER = 'assets/vendor/pdfjs-6.5.438/web/viewer.html'
  # Contents entries every issue has; they say nothing about what is in this one.
  ROUTINE_ENTRY = /\A(a letter|letter from|message|editor|president|announcement|(our )?partner|mail|notice|foray \d{4} registration)/i

  module_function

  def omphalina
    @omphalina ||= YAML.safe_load_file(OMPHALINA).sort_by { |v| -v['volume'] }
  end

  def omphalina_details
    @omphalina_details ||= YAML.safe_load_file(OMPHALINA_DETAILS) || {}
  end

  def volume_page(volume) = "omphalina/volume-#{volume}/index.html"
  def issue_page(volume, issue) = "omphalina/volume-#{volume}/issue-#{issue}.html"
  def issue_cover(volume, issue) = "images/omphalina/covers/volume-#{volume}-issue-#{issue}.jpg"

  # Every issue, oldest first, as [volume, issue] pairs of catalogue entries.
  def omphalina_issues
    omphalina.reverse.flat_map { |v| v['issues'].map { |i| [v, i] } }
  end

  # { page => [volume, issue] }; issue is nil for a volume page.
  def omphalina_index
    @omphalina_index ||= omphalina.each_with_object({}) do |v, index|
      index[volume_page(v['volume'])] = [v, nil]
      v['issues'].each { |i| index[issue_page(v['volume'], i['issue'])] = [v, i] }
    end
  end

  def volume_for(page) = (omphalina_index[page] || []).then { |vol, issue| vol unless issue }
  def volume_label(vol) = "Volume #{vol['volume']} (#{vol['year']})"
  def detail_for(vol, issue) = omphalina_details["#{vol['volume']}-#{issue['issue']}"] || {}

  # "April 2022" for an issue dated "2022-04"; nil when the catalogue has no date.
  def issue_month(issue)
    return unless issue['date']

    year, month = issue['date'].split('-').map(&:to_i)
    "#{Date::MONTHNAMES[month]} #{year}"
  end

  def highlights(vol, issue, count)
    detail_for(vol, issue).fetch('contents', []).grep_v(ROUTINE_ENTRY).first(count)
  end

  # Registry entries, in the same shape as layout/site-nav.yml.
  def omphalina_entries
    omphalina.flat_map do |v|
      volume = {
        'file' => volume_page(v['volume']), 'name' => "Volume #{v['volume']}", 'parent' => 'omphalina.html',
        'schema_type' => 'CollectionPage',
        'description' => "Omphalina Volume #{v['volume']}, #{v['year']}: the contents of each issue of the Foray Newfoundland and Labrador newsletter, with PDF downloads."
      }
      [volume] + v['issues'].map do |i|
        { 'file' => issue_page(v['volume'], i['issue']), 'name' => "Issue #{i['issue']}", 'parent' => volume['file'],
          'description' => issue_description(v, i) }
      end
    end
  end

  # 70 to 160 characters, unique because it names the volume and issue.
  def issue_description(vol, issue)
    date = issue_month(issue)
    lead = "Omphalina Volume #{vol['volume']}, Issue #{issue['issue']}#{" (#{date})" if date}"
    topics = highlights(vol, issue, 3).map { |t| t.sub(/,? by .*\z/, '') }.join('; ')
    text = topics.empty? ? lead : "#{lead}: #{topics}"
    text = "#{text}. Contents and PDF download from Foray Newfoundland and Labrador." if text.length < 100
    text.length > 160 ? "#{text[0, 157].sub(/\W+\w*\z/, '')}..." : text
  end

  def jpeg_size(path)
    data = File.binread(File.join(ROOT, path))
    at = 2
    while at < data.bytesize
      marker = data.getbyte(at + 1)
      return data[at + 5, 4].unpack('nn').reverse if (0xC0..0xC3).cover?(marker)

      at += 2 + data[at + 2, 2].unpack1('n')
    end
    raise "#{path} has no JPEG size"
  end

  def cover_image(vol, issue, alt)
    path = issue_cover(vol['volume'], issue['issue'])
    w, h = jpeg_size(path)
    %(<img src="#{path}" alt="#{alt}" width="#{w}" height="#{h}" decoding="async">)
  end

  def megabytes(bytes) = bytes && "#{[(bytes / 1e6).round, 1].max} MB"

  def pdf_link(vol, issue, css = 'issue-download')
    size = megabytes(detail_for(vol, issue)['bytes'])
    label = "Volume #{vol['volume']}, Issue #{issue['issue']}"
    %(<a class="#{css}" href="#{pdf_href(issue['pdf'])}" target="_blank" rel="noopener noreferrer">Download PDF<span class="visually-hidden"> of #{label}</span>#{" (#{size})" if size}<span class="visually-hidden"> (opens in a new tab)</span></a>)
  end

  # A plain link to the reader; assets/scripts/site.js opens it in a frame on the page where the screen allows.
  def read_link(vol, issue)
    label = "Volume #{vol['volume']}, Issue #{issue['issue']}"
    %(<a class="issue-button issue-button-primary" href="#{PDF_READER}?file=/#{pdf_href(issue['pdf'])}" data-reader="Omphalina #{label}">Read online<span class="visually-hidden">: #{label}</span></a>)
  end

  def reader_frame
    %(<div class="pdf-reader" hidden>\n  <p><button type="button" class="issue-button" data-reader-fullscreen>Full screen</button> <button type="button" class="issue-button" data-reader-close>Close reader</button></p>\n</div>\n)
  end

  def issue_facts(vol, issue)
    d = detail_for(vol, issue)
    facts = []
    facts << "<dt>Published</dt><dd>#{issue_month(issue)}</dd>" if issue['date']
    facts << "<dt>Editor</dt><dd>#{CGI.escapeHTML(d['editor'])}</dd>" if d['editor']
    length = [d['pages'] && "#{d['pages']} pages", megabytes(d['bytes'])].compact.join(', ')
    facts << "<dt>PDF</dt><dd>#{length}</dd>" unless length.empty?
    %(<dl class="issue-facts">#{facts.join}</dl>)
  end

  def contents_list(vol, issue)
    items = detail_for(vol, issue).fetch('contents', []).map { |c| "  <li>#{CGI.escapeHTML(c)}</li>\n" }
    items.empty? ? '' : %(<h2>In this issue</h2>\n<ul class="issue-toc">\n#{items.join}</ul>\n)
  end

  def pager(label, previous, following)
    links = []
    links << %(<a class="pager-previous" href="#{page_href(previous[0])}" rel="prev">&larr; #{previous[1]}</a>) if previous
    links << %(<a class="pager-next" href="#{page_href(following[0])}" rel="next">#{following[1]} &rarr;</a>) if following
    %(<nav class="issue-pager" aria-label="#{label}">#{links.join}</nav>\n)
  end

  # The body of a volume or issue page.
  def omphalina_page(page)
    vol, issue = omphalina_index[page]
    return '' unless vol

    issue ? issue_body(vol, issue) : volume_body(vol)
  end

  def issue_body(vol, issue)
    label = "Volume #{vol['volume']}, Issue #{issue['issue']}"
    all = omphalina_issues
    at = all.index([vol, issue])
    link = ->((v, i)) { [issue_page(v['volume'], i['issue']), "Volume #{v['volume']}, Issue #{i['issue']}"] }
    [
      %(<h1>Omphalina #{label}</h1>\n),
      %(<div class="issue-head">\n),
      %(  <a class="issue-cover" href="#{pdf_href(issue['pdf'])}" target="_blank" rel="noopener noreferrer">#{cover_image(vol, issue, "Cover of Omphalina #{label}")}<span class="visually-hidden">Download the PDF (opens in a new tab)</span></a>\n),
      %(  <div>\n    #{issue_facts(vol, issue)}\n    <p>#{read_link(vol, issue)} #{pdf_link(vol, issue, 'issue-button')}</p>\n  </div>\n),
      %(</div>\n),
      reader_frame,
      contents_list(vol, issue),
      pager('Other issues', (link.(all[at - 1]) if at.positive?), (all[at + 1] && link.(all[at + 1]))),
      %(<p><a href="#{page_href(volume_page(vol['volume']))}">All issues in Volume #{vol['volume']}</a></p>\n)
    ].join
  end

  def volume_body(vol)
    issues = vol['issues']
    months = issues.map { |i| issue_month(i) }.compact
    editors = issues.map { |i| detail_for(vol, i)['editor'] }.compact.uniq
    summary = ["#{issues.size} #{issues.size == 1 ? 'issue' : 'issues'}", [months.first, months.last].compact.uniq.join(' to ')]
    rows = issues.map do |i|
      label = "Volume #{vol['volume']}, Issue #{i['issue']}"
      href = page_href(issue_page(vol['volume'], i['issue']))
      d = detail_for(vol, i)
      meta = [issue_month(i), d['editor'] && "Editor: #{CGI.escapeHTML(d['editor'])}", d['pages'] && "#{d['pages']} pages"].compact
      topics = highlights(vol, i, 4).map { |t| "<li>#{CGI.escapeHTML(t)}</li>" }.join
      [
        %(  <li class="issue-row">\n),
        %(    <a class="issue-cover" href="#{href}" tabindex="-1" aria-hidden="true">#{cover_image(vol, i, '')}</a>\n),
        %(    <div>\n      <h2><a href="#{href}">#{label}</a></h2>\n),
        %(      <p class="issue-meta">#{meta.join(' &middot; ')}</p>\n),
        (topics.empty? ? '' : %(      <ul class="issue-highlights">#{topics}</ul>\n)),
        %(      <p class="issue-actions"><a href="#{href}">View issue<span class="visually-hidden">: #{label}</span></a> #{pdf_link(vol, i)}</p>\n),
        %(    </div>\n  </li>\n)
      ].join
    end
    others = omphalina.reverse
    at = others.index(vol)
    link = ->(v) { [volume_page(v['volume']), volume_label(v)] }
    [
      %(<h1>Omphalina #{volume_label(vol)}</h1>\n),
      %(<p>#{summary.reject(&:empty?).join(', ')}.#{" Edited by #{CGI.escapeHTML(editors.join('; '))}." unless editors.empty?}</p>\n),
      %(<ul class="issue-rows">\n#{rows.join}</ul>\n),
      pager('Other volumes', (link.(others[at - 1]) if at.positive?), (others[at + 1] && link.(others[at + 1]))),
      %(<p><a href="omphalina.html">All Omphalina volumes</a></p>\n)
    ].join
  end

  # Volume list for the Omphalina overview: one media card per volume, newest first, first cover on the right.
  def volume_list
    cards = omphalina.map do |v|
      first = v['issues'].first
      w, h = jpeg_size(issue_cover(v['volume'], first['issue']))
      count = v['issues'].size
      out = +%(  <li class="media-card">\n    <div class="media-card-body">\n)
      out << %(      <h3>#{volume_label(v)}</h3>\n      <p>#{count} #{count == 1 ? 'issue' : 'issues'}</p>\n)
      out << %(      <p class="media-card-link"><a class="stretched-link" href="#{page_href(volume_page(v['volume']))}">Browse Volume #{v['volume']}</a></p>\n    </div>\n)
      out << %(    <img class="media-card-img" src="#{issue_cover(v['volume'], first['issue'])}" alt="" width="#{w}" height="#{h}" loading="lazy" decoding="async">\n  </li>\n)
    end
    %(<ul class="report-list">\n#{cards.join}</ul>\n)
  end

  # The newest issue, for current_issue.html.
  def current_issue
    vol = omphalina.first
    issue = vol['issues'].last
    label = "Volume #{vol['volume']}, No. #{issue['issue']}"
    [
      %(<h1>Current Issue of Omphalina (#{label})</h1>\n),
      %(<div class="issue-head">\n),
      %(  <a class="issue-cover" href="#{pdf_href(issue['pdf'])}" target="_blank" rel="noopener noreferrer">#{cover_image(vol, issue, "Cover of Omphalina #{label}, the current issue")}<span class="visually-hidden">Download #{label} (PDF, opens in a new tab)</span></a>\n),
      %(  <div>\n),
      %(    <p>Omphalina is the newsletter of Foray Newfoundland and Labrador. It is available as a PDF that can be read on phones, tablets and computers, or printed in colour.</p>\n),
      %(    #{issue_facts(vol, issue)}\n),
      %(    <p>#{read_link(vol, issue)} #{pdf_link(vol, issue, 'issue-button')} <a href="#{page_href(issue_page(vol['volume'], issue['issue']))}">View the issue page</a></p>\n),
      %(  </div>\n),
      %(</div>\n),
      reader_frame,
      contents_list(vol, issue)
    ].join
  end

  # Menu links, one per volume, for the {{omphalina-volumes}} token in layout/partials/nav.html.
  def omphalina_menu
    omphalina.map do |v|
      %(<li><a class="dropdown-item" href="#{page_href(volume_page(v['volume']))}">Vol #{v['volume']}, #{v['year']}</a></li>\n)
    end.join
  end

  # Creates the page files that the catalogue lists and the repository lacks; render fills them in.
  def create_omphalina_pages
    omphalina_index.keys.map { |page| File.join(ROOT, page) }.reject { |path| File.exist?(path) }.map do |path|
      FileUtils.mkdir_p(File.dirname(path))
      FileUtils.cp(OMPHALINA_TEMPLATE, path)
      path
    end
  end
end
