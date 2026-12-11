# frozen_string_literal: true

require 'nokogiri'
require_relative '../scripts/apply_layout'

RSpec.describe 'Omphalina contributor pages' do
  def doc(page) = Nokogiri::HTML(File.read(File.join(ApplyLayout::ROOT, page), encoding: 'UTF-8'))

  let(:people) { ApplyLayout.contributors }

  it 'has one page for every listed person with a contribution, linked from the index' do
    expect(people.keys.reject { |page| File.exist?(File.join(ApplyLayout::ROOT, page)) }).to eq([])
    expect(ApplyLayout.stale_contributor_pages).to eq([])
    links = doc(ApplyLayout::CONTRIBUTORS_INDEX).css('section.content ul a').map { |a| "#{a['href']}index.html" }
    expect(links).to match_array(people.keys)
  end

  it 'gives each tab a panel with contributions, and works without JavaScript' do
    broken = people.keys.reject do |page|
      html = doc(page)
      buttons = html.css('[data-contributions] [role=tab]')
      buttons.any? && html.at_css('[role=tablist]').key?('hidden') && html.css('.tab-content').empty? &&
        buttons.all? { |b| html.at_css("#{b['data-bs-target']} li a[href^='omphalina/']") }
    end
    expect(broken).to eq([])
  end

  it 'links contributions only to issues and pages that exist' do
    bad = people.keys.flat_map { |page| doc(page).css('section.content a[href^="omphalina/"]').map { |a| a['href'] } }.uniq.reject do |href|
      file, anchor = href.split('#', 2)
      File.exist?(File.join(ApplyLayout::ROOT, file.sub(%r{/\z}, '/index.html'))) && (anchor.nil? || anchor.match?(/\Apage-\d+\z/))
    end
    expect(bad).to eq([])
  end

  it 'shows a picture for each piece of work, taken from the page it is on' do
    missing = people.keys.flat_map { |page| doc(page).css('[data-contributions] img').map { |i| i['src'] } }.uniq
                    .reject { |src| File.exist?(File.join(ApplyLayout::ROOT, src)) }
    expect(missing).to eq([])
    expect(OmphalinaContributors.thumbnail('3-6', 4)).to eq('images/omphalina/pages/3-6/page-4.jpg')
  end

  it "gives each issue a contributors tab that counts people and turns the reader to their pages" do
    html = doc('omphalina/volume-14/issue-2.html')
    people_links = html.css('#contributors .issue-toc a[target=_blank]')
    names = people_links.map { |a| a['href'] }.uniq
    expect(html.css('#contributors .issue-toc li').all? { |li| li.at_css('a[data-reader-page]') }).to be(true)
    expect(html.at_css('#contributors-tab .tab-count').text).to eq(names.size.to_s)
    expect(html.css('#overview .issue-toc li')).not_to be_empty
    jumps = html.css('#contributors a[data-reader-page]')
    expect(jumps).not_to be_empty
    expect(jumps.all? { |a| a['href'].end_with?(".pdf#page=#{a['data-reader-page']}") }).to be(true)
  end

  it 'marks new-tab, external and reader links with icons, and says "new tab" in words' do
    css = File.read(File.join(ApplyLayout::ROOT, 'assets/styles/site.css'), encoding: 'UTF-8')
    expect(css).to include('a[target="_blank"]', 'a[href^="http"]', 'a[data-reader-page]', 'Font Awesome Free')
    expect(File.read(File.join(ApplyLayout::ROOT, 'assets/scripts/site.js'))).to include('(opens in a new tab)')
  end

  it 'is reachable from the Omphalina menu' do
    expect(File.read(File.join(ApplyLayout::ROOT, 'omphalina.html'), encoding: 'UTF-8')).to include('href="contributors/"')
  end

  it 'has the tab styles in the trimmed Bootstrap stylesheet' do
    css = File.read(File.join(ApplyLayout::ROOT, 'assets/vendor/bootstrap/bootstrap-nav.css'), encoding: 'UTF-8')
    expect(css).to include('.nav-tabs', '.tab-content')
  end
end
