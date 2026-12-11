# frozen_string_literal: true

require_relative '../scripts/apply_layout'

RSpec.describe 'Google Analytics' do
  def head(id)
    previous = ENV.fetch('GA_MEASUREMENT_ID', nil)
    ENV['GA_MEASUREMENT_ID'] = id
    ApplyLayout.render("<!-- layout:head -->\n<!-- /layout:head -->\n", 'index.html')
  ensure
    ENV['GA_MEASUREMENT_ID'] = previous
  end

  it 'is left out unless the build is given an ID' do
    expect(head(nil)).not_to match(/googletagmanager|gtag|\{\{analytics/)
    expect(head('')).to eq(head(nil))
  end

  it 'is added with the ID it is given, and refuses anything else' do
    expect(head('G-TEST123')).to include('gtag/js?id=G-TEST123', "gtag('config', 'G-TEST123');")
    expect { head("G-1');alert(1)//") }.to raise_error(ArgumentError)
  end

  it 'is given an ID by Netlify for the live site only' do
    toml = File.read(File.join(ApplyLayout::ROOT, 'netlify.toml'))
    expect(toml.scan(/GA_MEASUREMENT_ID/).size).to eq(1)
    expect(toml).to match(/\[context\.production\.environment\]\n\s+GA_MEASUREMENT_ID = "G-[A-Z0-9]+"/)
  end

  it 'is not in any committed page' do
    pages = Dir.glob(File.join(ApplyLayout::ROOT, '{*.html,omphalina/**/*.html,contributors/**/*.html,layout/**/*.html}'))
    expect(pages.select { |p| File.read(p, encoding: 'UTF-8').include?('googletagmanager') }).to eq([])
  end
end

RSpec.describe 'Analytics events' do
  let(:script) { File.read(File.join(ApplyLayout::ROOT, 'assets/scripts/site.js'), encoding: 'UTF-8') }

  it 'documents exactly the events the script sends' do
    documented = File.read(File.join(ApplyLayout::ROOT, 'README.md'), encoding: 'UTF-8')[/## Analytics events.*?(?=\n## )/m].scan(/^\| `(\w+)`/).flatten
    expect(script.scan(/track\('(\w+)'/).flatten.uniq).to match_array(documented)
  end

  it 'never sends an email address' do
    expect(script).to include("track('email_click');")
  end
end
