# frozen_string_literal: true

require_relative '../scripts/apply_layout'

RSpec.describe 'Current issue' do
  let(:root) { ApplyLayout::ROOT }
  let(:newest) { ApplyLayout.current_issue_href }

  it 'is the page of the newest issue in the catalogue' do
    vol = ApplyLayout.omphalina.first
    expect(newest).to eq("omphalina/volume-#{vol['volume']}/issue-#{vol['issues'].last['issue']}.html")
    expect(File).to exist(File.join(root, newest))
  end

  it 'redirects the old address there' do
    rules = File.read(File.join(root, '_redirects'))
    expect(rules).to include("/current_issue.html /#{newest} 302", "/current_issue /#{newest} 302")
    expect(File).not_to exist(File.join(root, 'current_issue.html'))
  end

  it 'is linked directly from the menu and the Omphalina page' do
    %w[index.html omphalina.html omphalina/volume-4/issue-1.html].each do |page|
      html = File.read(File.join(root, page), encoding: 'UTF-8')
      expect(html.scan(/href="([^"]*)"[^>]*? data-current-issue>/).flatten.uniq).to eq([newest])
      expect(html).not_to include('href="current_issue.html"')
    end
  end
end
