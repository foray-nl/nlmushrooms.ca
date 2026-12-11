# frozen_string_literal: true

require 'json'
require 'yaml'
require_relative '../scripts/apply_layout'

RSpec.describe 'Past Forays directory (layout/forays.yml)' do
  let(:root) { ApplyLayout::ROOT }
  let(:forays) { ApplyLayout.forays }
  let(:directory) { File.read(File.join(root, 'past_forays.html')) }

  it 'lists forays newest first' do
    years = directory.scan(/id="foray-(\d{4})"/).flatten.map(&:to_i)
    expect(years).to eq(years.sort.reverse)
    expect(years).to eq(forays.map { |f| f['year'] })
  end

  it 'has unique years and existing foray pages and card images' do
    expect(forays.map { |f| f['year'] }.uniq.size).to eq(forays.size)
    forays.each do |f|
      expect(File.exist?(File.join(root, f['page']))).to be(true), "#{f['page']} missing" if f['page']
      expect(File.exist?(File.join(root, 'images', 'forays', "#{f['year']}.jpg"))).to be(true), "card image #{f['year']}" if f['art']
    end
  end

  it 'redirects the old foray_reports URLs to past_forays.html' do
    toml = File.read(File.join(root, 'netlify.toml'))
    %w[/foray_reports.html /foray_reports].each do |from|
      expect(toml).to match(%r{from = "#{from}"\n\s*to = "/past_forays.html"\n\s*status = 301})
    end
  end

  it 'emits Event JSON-LD on every foray page that has dates' do
    forays.select { |f| f['page'] && f['start'] }.each do |f|
      html = File.read(File.join(root, f['page']))
      graph = JSON.parse(html[%r{<script type="application/ld\+json">\n(.*?)\n\s*</script>}m, 1])['@graph']
      event = graph.find { |n| n['@type'] == 'Event' }
      expect(event).not_to be_nil, "#{f['page']} has no Event"
      expect(event['startDate']).to eq(f['start'].to_s)
      expect(event['endDate']).to eq(f['end'].to_s)
      expect(event['organizer']).to eq('@id' => "#{ApplyLayout.site['url']}/#organization")
    end
  end

  it 'links a report published in Omphalina to that issue page, and only standalone reports to a PDF' do
    %w[foray_reports_all.html past_forays.html].each do |page|
      hrefs = File.read(File.join(ApplyLayout::ROOT, page), encoding: 'UTF-8').scan(/href="([^"]+)">Report \(/).flatten
      expect(hrefs.grep(%r{omphalina/.*\.pdf})).to eq([])
      expect(hrefs).to include('omphalina/volume-9/issue-9.html#page-6')
      hrefs.each { |h| expect(File).to exist(File.join(ApplyLayout::ROOT, h.sub(/#.*/, '').gsub('%20', ' '))) }
    end
  end

  it 'gives every foray that was not skipped a page, linked from the directory' do
    forays.reject { |f| f['status'] == 'not_held' }.each do |f|
      file = ApplyLayout.foray_file(f)
      expect(File).to exist(File.join(root, file))
      expect(directory).to include(%(<a href="#{file}">#{f['name']}</a>))
    end
    expect(File).not_to exist(File.join(root, 'foray_2021.html'))
  end

  it 'shows each year its report and species lists, and the files exist' do
    forays.each do |f|
      (f['species_lists'] || []).each { |l| expect(File).to exist(File.join(root, l['file'])) }
      next unless ApplyLayout.foray_file(f) && f['year'] < 2026

      html = File.read(File.join(root, ApplyLayout.foray_file(f)), encoding: 'UTF-8')
      expect(html).to include('<h2>Foray records</h2>')
      ApplyLayout.record_links(f).each { |link| expect(html).to include(link) }
    end
  end

  it 'opens each report published in Omphalina at a page the issue has' do
    forays.each do |f|
      vol, issue = ApplyLayout.report_issue(f)
      next unless issue

      pages = ApplyLayout.omphalina_details.dig("#{vol['volume']}-#{issue['issue']}", 'pages')
      expect(f['report_page']).to be_between(1, pages).inclusive, "#{f['year']} needs report_page"
      expect(ApplyLayout.report_href(f)).to end_with("#page-#{f['report_page']}")
    end
  end
end
