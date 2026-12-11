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

  it 'is reachable from the Omphalina menu' do
    expect(File.read(File.join(ApplyLayout::ROOT, 'omphalina.html'), encoding: 'UTF-8')).to include('href="contributors/"')
  end

  it 'has the tab styles in the trimmed Bootstrap stylesheet' do
    css = File.read(File.join(ApplyLayout::ROOT, 'assets/vendor/bootstrap/bootstrap-nav.css'), encoding: 'UTF-8')
    expect(css).to include('.nav-tabs', '.tab-content')
  end
end
