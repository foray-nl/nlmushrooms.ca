require 'spec_helper'
require_relative '../scripts/apply_layout'
require_relative '../scripts/omphalina_sync'
require_relative 'support/internal_links'

RSpec.describe 'Omphalina volume and issue pages' do
  let(:root) { ApplyLayout::ROOT }
  let(:netlify) { File.read(File.join(root, 'netlify.toml')) }
  let(:redirects) { netlify.scan(/from = "([^"]+)"\s+to = "([^"]+)"/).to_h }

  it 'links home as "/", since Netlify turns "index.html" into the current folder' do
    pages = Dir.glob(File.join(ApplyLayout::ROOT, '{*.html,omphalina/**/*.html,contributors/**/*.html}'))
    bad = pages.select { |p| File.read(p, encoding: 'UTF-8').match?(%r{href=["'](\./|/)?index\.html}) }
    expect(bad.map { |p| p.delete_prefix("#{ApplyLayout::ROOT}/") }).to eq([])
  end

  it 'has a page and a cover for every volume and issue' do
    ApplyLayout.omphalina_index.each_key { |page| expect(File).to exist(File.join(root, page)) }
    ApplyLayout.omphalina_issues.each do |v, i|
      expect(File).to exist(File.join(root, ApplyLayout.issue_cover(v['volume'], i['issue'])))
    end
  end

  it 'stores every issue PDF under its volume with its descriptive name' do
    ApplyLayout.omphalina_issues.each do |v, i|
      expect(i['pdf']).to eq(OmphalinaSync.pdf_path(v['volume'], i['issue'], i['date']))
      expect(File).to exist(File.join(root, i['pdf']))
    end
  end

  it 'lists the whole contents on the issue page, with nothing collapsed' do
    html = File.read(File.join(root, 'omphalina/volume-17/issue-1.html'), encoding: 'UTF-8')
    count = ApplyLayout.omphalina_details.fetch('17-1')['contents'].size
    expect(html[%r{<ul class="issue-toc">.*?</ul>}m].scan('<li>').size).to eq(count)
    expect(html).not_to include('<details')
  end

  it 'offers each issue in the vendored PDF reader, which reads only the pages asked for' do
    html = File.read(File.join(root, 'omphalina/volume-17/issue-1.html'), encoding: 'UTF-8')
    pdf = ApplyLayout.omphalina.first['issues'].first['pdf']
    expect(html).to include(%(href="#{ApplyLayout::PDF_READER}?file=/#{pdf}"), 'class="pdf-reader" id="pdf-reader"')
    expect(html.index('class="issue-toc"')).to be < html.index('id="pdf-reader"')
    expect(html.index('id="pdf-reader"')).to be < html.index('class="issue-pager"')
    web = File.dirname(File.join(root, ApplyLayout::PDF_READER))
    expect(File.read(File.join(web, 'viewer.html'))).to include('<script src="reader-config.js"></script>')
    expect(File.read(File.join(web, 'reader-config.js'))).to include("'disableAutoFetch', true")
  end

  it 'gives every issue description a unique 70 to 160 characters' do
    descriptions = ApplyLayout.omphalina_entries.map { |e| e['description'] }
    expect(descriptions.uniq.size).to eq(descriptions.size)
    descriptions.each { |d| expect(d.length).to be_between(70, 160).inclusive }
  end

  # The missing-files spec forgives redirected addresses; the site's own links must not rely on redirects.
  it 'never links to an address that only works through a redirect' do
    InternalLinks.missing.each_key { |path| expect(redirects.keys).not_to include("/#{path.gsub(' ', '%20')}") }
    YAML.safe_load_file(ApplyLayout::FORAYS, permitted_classes: [Date]).each do |foray|
      [foray['report'], foray.dig('art', 'pdf')].compact.grep(/\Aomphal/).each { |pdf| expect(File).to exist(File.join(root, pdf)) }
    end
  end

  it 'redirects old addresses straight to a page or file that exists' do
    old = redirects.select { |from, _| from.start_with?('/omphaline/', '/omphalina_', '/page3', '/page40') }
    expect(old.keys.count { |from| from.start_with?('/omphaline/') }).to eq(103)
    old.each_value do |to|
      expect(redirects).not_to have_key(to)
      expect(File).to exist(File.join(root, to.end_with?('/') ? "#{to}index.html" : to)), "#{to} is missing"
    end
  end
end
