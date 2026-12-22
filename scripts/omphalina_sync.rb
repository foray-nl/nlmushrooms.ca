#!/usr/bin/env ruby
# frozen_string_literal: true

# Brings Omphalina up to date from Memorial University's open archive: downloads issues that layout/omphalina.yml
# does not list, makes their cover images and adds them to the catalogue; scripts/build.sh then makes their pages,
# menu links and sitemap entries. Needs openssl, pdfinfo and pdftoppm (poppler-utils) and Git LFS.
#
#   ruby scripts/omphalina_sync.rb            list the missing issues (changes nothing)
#   ruby scripts/omphalina_sync.rb --apply    download and add them, then run scripts/build.sh
require 'json'
require 'net/http'
require 'openssl'
require 'open3'
require 'yaml'
require 'fileutils'
require 'date'
require_relative 'omphalina_contributors'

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

  # omphalina/volume-17/omphalina-volume-17-issue-1-september-2026.pdf
  def pdf_path(volume, issue, date)
    year, month = date.to_s.split('-')
    suffix = "-#{Date::MONTHNAMES[month.to_i].downcase}-#{year}" if month
    "omphalina/volume-#{volume}/omphalina-volume-#{volume}-issue-#{issue}#{suffix}.pdf"
  end

  def cover_path(volume, issue) = "images/omphalina/covers/volume-#{volume}-issue-#{issue}.jpg"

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
  def add_issue(catalogue, issue, pdf)
    volume = catalogue.find { |v| v['volume'] == issue[:volume] }
    unless volume
      volume = { 'volume' => issue[:volume], 'year' => issue[:year], 'issues' => [] }
      catalogue << volume
      catalogue.sort_by! { |v| -v['volume'] }
    end
    volume['issues'] << { 'issue' => issue[:issue], 'date' => issue[:date], 'pdf' => pdf }.compact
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
  def person(name) = name =~ /\A([^,.]+)[,.]\s*([^,]+)/ ? "#{$2.strip} #{$1.strip}" : name

  def people(record, keys)
    keys.flat_map { |k| field(record, k).split(';') }.map(&:strip).reject(&:empty?).map { |n| person(n) }.uniq
  end

  def editor_name(record) = people(record, %w[creato editor]).join(' and ')

  # Everyone the archive names as contributing, whatever their part in the issue.
  def contributor_names(record)
    people(record, record.fetch('fields', []).map { |f| f['key'] }.grep(/\Acontr/))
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
    entry['contributors'] ||= contributor_names(record) unless contributor_names(record).empty?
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
      issues = v['issues'].map { |i| "    - { issue: #{i['issue']}, #{%(date: "#{i['date']}", ) if i['date']}pdf: #{i['pdf'].to_json} }\n" }
      "- volume: #{v['volume']}\n  year: #{v['year']}\n  issues:\n#{issues.join}"
    end
    header + body.join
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

  # Renders the PDF's first page as the issue's cover.
  def render_cover(pdf, cover)
    FileUtils.mkdir_p(File.dirname(File.join(ROOT, cover)))
    run!('pdftoppm', '-jpeg', '-jpegopt', 'quality=82,progressive=y', '-singlefile', '-f', '1', '-scale-to-x', '600', '-scale-to-y', '-1',
         File.join(ROOT, pdf), File.join(ROOT, cover.delete_suffix('.jpg')))
  end

  # Downloads the whole issue as one PDF and renders its cover.
  def fetch(issue)
    pdf = pdf_path(issue[:volume], issue[:issue], issue[:date])
    record = JSON.parse(get("#{API}/singleitem/collection/omphalina/id/#{issue[:id]}"))
    data = get(pdf_url(record, issue[:id]))
    raise "#{pdf}: the archive did not return a PDF" unless data.start_with?('%PDF')

    FileUtils.mkdir_p(File.dirname(File.join(ROOT, pdf)))
    File.binwrite(File.join(ROOT, pdf), data)
    pages = run!('pdfinfo', File.join(ROOT, pdf))[/^Pages:\s+(\d+)/, 1].to_i
    expected = record.dig('objectInfo', 'page')
    raise "#{pdf}: #{pages} pages, archive lists #{expected.size}" if expected && expected.size != pages

    printed = printed_number(run!('pdftotext', '-l', '3', File.join(ROOT, pdf), '-'))
    wanted = [issue[:volume], issue[:issue]]
    raise "#{pdf}: the PDF says Volume #{printed[0]}, No. #{printed[1]}" if printed && printed != wanted

    render_cover(pdf, cover_path(issue[:volume], issue[:issue]))
    note = printed ? 'number matches the PDF' : 'CHECK THE COVER: no volume/number readable in the PDF'
    puts "added Volume #{issue[:volume]}, No. #{issue[:issue]} (#{pages} pages, #{(data.bytesize / 1e6).round(1)} MB, #{note})"
    pdf
  end

  def run(argv)
    path = File.join(ROOT, 'layout/omphalina.yml')
    text = File.read(path, encoding: 'UTF-8')
    catalogue = YAML.safe_load(text)
    archive = archive_issues(archive_list)
    todo = missing(archive, catalogue)
    puts todo.empty? ? 'Catalogue is up to date.' : todo.map { |i| "missing: Volume #{i[:volume]}, No. #{i[:issue]} (#{i[:year]})" }
    return 0 unless argv.include?('--apply')

    todo.each { |issue| add_issue(catalogue, issue, fetch(issue)) }
    fill_dates(catalogue, archive)
    File.write(path, catalogue_yaml(text[/\A(?:#[^\n]*\n|\n)*/], catalogue))
    write_details(todo, catalogue)
    OmphalinaContributors.run if todo.any?
    0
  end
end

exit(OmphalinaSync.run(ARGV)) if $PROGRAM_NAME == __FILE__
