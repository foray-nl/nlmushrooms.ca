#!/usr/bin/env ruby
# frozen_string_literal: true

# Brings Omphalina up to date from Memorial University's open archive: downloads issues that layout/omphalina.yml
# does not list, makes their cover images, adds them to the catalogue and creates any new volume page, registry entry
# and nav link. Needs openssl, pdfinfo and pdftoppm (poppler-utils) and Git LFS.
#
#   ruby scripts/omphalina_sync.rb            list the missing issues (changes nothing)
#   ruby scripts/omphalina_sync.rb --apply    download and add them, then run scripts/build.sh
require 'json'
require 'net/http'
require 'openssl'
require 'open3'
require 'yaml'
require 'fileutils'

module OmphalinaSync
  ROOT = File.expand_path('..', __dir__)
  DETAILS = 'layout/omphalina-details.yml'
  HOST = 'collections.mun.ca'
  API = "https://#{HOST}/digital/api"
  TITLE = /vol\.\s*0*(\d+),\s*no\.\s*0*(\d+)\s*\((?:\d{1,2}\s+)?([a-z]+)\.?\s+((?:19|20)\d\d)\)/i
  MONTHS = %w[jan feb mar apr may jun jul aug sep oct nov dec].freeze

  module_function

  # [{id:, volume:, issue:, year:, date: "YYYY-MM"}] from the archive's search response.
  def archive_issues(json)
    json.fetch('items').map do |item|
      m = TITLE.match(item.fetch('title')) or raise "Unreadable archive title: #{item['title']}"
      month = MONTHS.index(m[3][0, 3].downcase) or raise "Unreadable archive title: #{item['title']}"
      { id: item.fetch('itemId').to_s, volume: m[1].to_i, issue: m[2].to_i, year: m[4].to_i,
        date: format('%<y>s-%<m>02d', y: m[4], m: month + 1) }
    end
  end

  # The archive has answered with other collections' items; that response is unusable, so ask again.
  def archive_list(attempts: 3, pause: 30)
    attempts.times do |n|
      sleep(pause) if n.positive?
      json = JSON.parse(get("#{API}/search/collection/omphalina/maxRecords/1000"))
      items = json.fetch('items')
      return json if items.any? && items.all? { |i| i['collectionAlias'] == 'omphalina' }
    end
    raise "The archive did not return the Omphalina list after #{attempts} attempts"
  end

  def missing(archive, catalogue)
    have = catalogue.flat_map { |v| v['issues'].map { |i| [v['volume'], i['issue']] } }
    archive.reject { |a| have.include?([a[:volume], a[:issue]]) }.sort_by { |a| [a[:volume], a[:issue]] }
  end

  # One page per year; a second volume starting in the same year gets its volume number added.
  def page_name(catalogue, volume, year)
    name = "omphalina_#{year}.html"
    catalogue.any? { |v| v['page'] == name } ? "omphalina_#{year}_v#{volume}.html" : name
  end

  ROMAN = { 'I' => 1, 'V' => 5, 'X' => 10, 'L' => 50 }.freeze
  MASTHEAD = /\bVol(?:ume|\.)?\s*([IVXL]+|\d+)\b[\s,.]*(?:No\.?|Issue|Number)\s*(\d+)/i

  def roman(text)
    return text.to_i if text.match?(/\A\d+\z/)

    values = text.upcase.chars.map { |c| ROMAN.fetch(c) }
    values.each_with_index.sum { |v, i| v < values.fetch(i + 1, 0) ? -v : v }
  end

  # [volume, issue] as printed in the PDF's text, or nil when none is readable.
  def printed_number(text)
    m = MASTHEAD.match(text)
    m && [roman(m[1]), m[2].to_i]
  end

  # Adds one issue to the catalogue; volumes stay newest first.
  def add_issue(catalogue, issue, pdf, thumb)
    volume = catalogue.find { |v| v['volume'] == issue[:volume] }
    unless volume
      volume = { 'volume' => issue[:volume], 'year' => issue[:year], 'page' => page_name(catalogue, issue[:volume], issue[:year]), 'issues' => [] }
      catalogue << volume
      catalogue.sort_by! { |v| -v['volume'] }
    end
    volume['issues'] << { 'issue' => issue[:issue], 'date' => issue[:date], 'pdf' => pdf, 'thumb' => thumb }.compact
    volume['issues'].sort_by! { |i| i['issue'] }
  end

  # Publication dates come from the archive's titles; entries without one get it here.
  def fill_dates(catalogue, archive)
    dates = archive.to_h { |a| [[a[:volume], a[:issue]], a[:date]] }
    catalogue.each do |volume|
      volume['issues'].each { |i| i['date'] ||= dates[[volume['volume'], i['issue']]] }
    end
  end

  def field(record, key) = record.fetch('fields', []).find { |f| f['key'] == key }&.fetch('value', nil).to_s

  # "Voitk, Andrus, 1940-" becomes "Andrus Voitk".
  def editor_name(record)
    names = %w[creato editor].flat_map { |k| field(record, k).split(';') }.map(&:strip).reject(&:empty?)
    names.map { |n| n =~ /\A([^,.]+)[,.]\s*([^,]+)/ ? "#{$2.strip} #{$1.strip}" : n }.uniq.join(' and ')
  end

  # The archive writes contents as "Title / Author -- Title / Author".
  def contents_list(record)
    # Cataloguers' name notes: "[ie. Greg Thorn]" goes, "[Greg] Thorn" loses its brackets.
    text = field(record, 'descri').gsub(/\s*\[ie\. [A-Z][^\]]*\]/, '').gsub(/\[(\p{Lu}\p{Ll}+)\](?=\s+\p{Lu})/, '\1')
    text.split(/\s+--\s+/).map { |c| c.gsub(%r{\s*/\s*(?:by\s+)?}, ', by ').gsub(/\s+/, ' ').strip }
                           .reject { |c| c.empty? || c.match?(/\A(our )?partners?\.?\z/i) }
  end

  # Fills what an issue's entry lacks, without overwriting. Page count and size need the real PDF (not an LFS pointer).
  def detail(entry, record, pdf_path)
    entry['editor'] ||= editor_name(record) unless editor_name(record).empty?
    entry['contents'] ||= contents_list(record) unless contents_list(record).empty?
    return entry unless pdf_path && File.binread(pdf_path, 4) == '%PDF'

    entry['pages'] ||= run!('pdfinfo', pdf_path)[/^Pages:\s+(\d+)/, 1].to_i
    entry['bytes'] ||= File.size(pdf_path)
    entry
  end

  def details_yaml(header, details)
    keys = details.keys.sort_by { |k| k.split('-').map(&:to_i) }.reverse
    header + keys.map { |k| "#{k.to_json}:\n" + details[k].map { |a, b| "  #{a}: #{b.to_json}\n" }.join }.join
  end

  def write_details(todo, catalogue)
    path = File.join(ROOT, DETAILS)
    text = File.read(path, encoding: 'UTF-8')
    details = YAML.safe_load(text) || {}
    todo.each do |issue|
      pdf = catalogue.find { |v| v['volume'] == issue[:volume] }['issues'].find { |i| i['issue'] == issue[:issue] }['pdf']
      record = JSON.parse(get("#{API}/singleitem/collection/omphalina/id/#{issue[:id]}"))
      entry = detail(details["#{issue[:volume]}-#{issue[:issue]}"] ||= {}, record, File.join(ROOT, pdf))
      count = entry.fetch('contents', []).size
      puts "added listing for Volume #{issue[:volume]}, No. #{issue[:issue]}: editor #{entry['editor'] || 'UNKNOWN'}, " \
           "#{count > 2 ? "#{count} contents entries" : "CHECK THE CONTENTS LIST in #{DETAILS}"}"
    end
    File.write(path, details_yaml(text[/\A(?:#[^\n]*\n|\n)*/], details))
  end

  def catalogue_yaml(header, catalogue)
    body = catalogue.map do |v|
      issues = v['issues'].map { |i| "    - { issue: #{i['issue']}, #{%(date: "#{i['date']}", ) if i['date']}pdf: #{i['pdf'].to_json}, thumb: #{i['thumb']} }\n" }
      "- volume: #{v['volume']}\n  year: #{v['year']}\n  page: #{v['page']}\n  issues:\n#{issues.join}"
    end
    header + body.join
  end

  # Inserts a volume's registry entry before the first older volume (or appends it).
  def register(site_nav, volume)
    return site_nav if site_nav.include?("- file: #{volume['page']}\n")

    entry = <<~YAML.gsub(/^/, '  ')
      - file: #{volume['page']}
        name: "Vol #{volume['volume']}, #{volume['year']}"
        parent: omphalina.html
        schema_type: CollectionPage
        description: "Omphalina Volume #{volume['volume']}, #{volume['year']}: download the issues of the Foray Newfoundland and Labrador newsletter published that year."
    YAML
    at = older_position(site_nav, /^  - file: omphalina_(\d{4})(?:_v\d+)?\.html$/, volume['year'])
    at ? site_nav.dup.insert(at, entry) : site_nav + entry
  end

  def link(nav, volume)
    return nav if nav.include?(%(href="#{volume['page']}"))

    at = older_position(nav, /^[ \t]*<li><a class="dropdown-item" href="omphalina_(\d{4})(?:_v\d+)?\.html">/, volume['year'])
    raise 'No older volume link in the nav partial' unless at

    indent = nav[at..][/\A[ \t]*/]
    nav.dup.insert(at, %(#{indent}<li><a class="dropdown-item" href="#{volume['page']}">Vol #{volume['volume']}, #{volume['year']}</a></li>\n))
  end

  def older_position(text, pattern, year)
    text.to_enum(:scan, pattern).map { Regexp.last_match }.find { |m| m[1].to_i <= year }&.begin(0)
  end

  def volume_page(template, template_volume, volume)
    template.gsub(template_volume['page'], volume['page'])
            .sub(%r{<h1>.*?</h1>}, "<h1>Omphalina Volume #{volume['volume']} (#{volume['year']})</h1>")
  end

  # The archive serves an incomplete certificate chain: fetch the missing intermediate. Verification stays on, and
  # the intermediate only helps reach a system root (it is not itself trusted).
  def cert_store
    @cert_store ||= begin
      leaf, = Open3.capture3('openssl', 's_client', '-connect', "#{HOST}:443", '-servername', HOST, stdin_data: '')
      text, = Open3.capture2('openssl', 'x509', '-noout', '-ext', 'authorityInfoAccess', stdin_data: leaf)
      store = OpenSSL::X509::Store.new.tap(&:set_default_paths)
      url = text[/CA Issuers - URI:(\S+)/, 1]
      store.add_cert(OpenSSL::X509::Certificate.new(Net::HTTP.get(URI(url)))) if url
      store
    end
  end

  def get(url)
    uri = URI(url)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, cert_store: cert_store, read_timeout: 300) do |http|
      res = http.get(uri.request_uri)
      raise "#{url}: HTTP #{res.code}" unless res.is_a?(Net::HTTPSuccess)

      res.body
    end
  end

  def run!(*cmd)
    out, status = Open3.capture2e(*cmd)
    raise "#{cmd.first} failed: #{out}" unless status.success?

    out
  end

  # The record's "pdf" field links the publisher's whole file; page-image items have no other single PDF.
  def pdf_url(record, id)
    field = record.fetch('fields', []).find { |f| f['key'] == 'pdf' }
    link = field && field['value'].to_s[%r{dai\.mun\.ca/PDFs/\S+?\.pdf}i]
    link ? "https://#{link}" : "#{API}/collection/omphalina/id/#{id}/download"
  end

  # Downloads the whole issue as one PDF and renders its first page as the cover.
  def fetch(issue)
    pdf = "omphaline/O-#{issue[:volume]}-#{issue[:issue]}.pdf"
    thumb = "images/omphalina/O-#{issue[:volume]}-#{issue[:issue]}.png"
    record = JSON.parse(get("#{API}/singleitem/collection/omphalina/id/#{issue[:id]}"))
    data = get(pdf_url(record, issue[:id]))
    raise "#{pdf}: the archive did not return a PDF" unless data.start_with?('%PDF')

    File.binwrite(File.join(ROOT, pdf), data)
    pages = run!('pdfinfo', File.join(ROOT, pdf))[/^Pages:\s+(\d+)/, 1].to_i
    expected = record.dig('objectInfo', 'page')
    raise "#{pdf}: #{pages} pages, archive lists #{expected.size}" if expected && expected.size != pages

    printed = printed_number(run!('pdftotext', '-l', '3', File.join(ROOT, pdf), '-'))
    wanted = [issue[:volume], issue[:issue]]
    raise "#{pdf}: the PDF says Volume #{printed[0]}, No. #{printed[1]}" if printed && printed != wanted

    FileUtils.mkdir_p(File.join(ROOT, 'images', 'omphalina'))
    run!('pdftoppm', '-png', '-singlefile', '-f', '1', '-scale-to-x', '208', '-scale-to-y', '-1',
         File.join(ROOT, pdf), File.join(ROOT, thumb.delete_suffix('.png')))
    note = printed ? 'number matches the PDF' : 'CHECK THE COVER: no volume/number readable in the PDF'
    puts "added Volume #{issue[:volume]}, No. #{issue[:issue]} (#{pages} pages, #{(data.bytesize / 1e6).round(1)} MB, #{note})"
    [pdf, thumb]
  end

  # Every catalogued volume has its page, registry entry and nav link.
  def scaffold(catalogue)
    paths = { nav: File.join(ROOT, 'layout/partials/nav.html'), site: File.join(ROOT, 'layout/site-nav.yml') }
    nav = File.read(paths[:nav], encoding: 'UTF-8')
    site = File.read(paths[:site], encoding: 'UTF-8')
    template_volume = catalogue.find { |v| File.exist?(File.join(ROOT, v['page'])) }
    template = File.read(File.join(ROOT, template_volume['page']), encoding: 'UTF-8')
    catalogue.each do |volume|
      page = File.join(ROOT, volume['page'])
      File.write(page, volume_page(template, template_volume, volume)) unless File.exist?(page)
      site = register(site, volume)
      nav = link(nav, volume)
    end
    File.write(paths[:nav], nav)
    File.write(paths[:site], site)
  end

  def run(argv)
    path = File.join(ROOT, 'layout/omphalina.yml')
    text = File.read(path, encoding: 'UTF-8')
    catalogue = YAML.safe_load(text)
    archive = archive_issues(archive_list)
    todo = missing(archive, catalogue)
    puts todo.empty? ? 'Catalogue is up to date.' : todo.map { |i| "missing: Volume #{i[:volume]}, No. #{i[:issue]} (#{i[:year]})" }
    return 0 unless argv.include?('--apply')

    todo.each { |issue| add_issue(catalogue, issue, *fetch(issue)) }
    fill_dates(catalogue, archive)
    File.write(path, catalogue_yaml(text[/\A(?:#[^\n]*\n|\n)*/], catalogue))
    write_details(todo, catalogue)
    scaffold(catalogue)
    0
  end
end

exit(OmphalinaSync.run(ARGV)) if $PROGRAM_NAME == __FILE__
