require 'spec_helper'

RSpec.describe 'Netlify build' do
  let(:toml) { File.read('netlify.toml') }

  it 'builds the pages with scripts/build.sh' do
    expect(toml).to include('command = "bundle exec bash scripts/build.sh"', 'publish = "."')
    expect(File.read('scripts/build.sh')).to include('ruby scripts/apply_layout.rb', 'ruby sitemap.rb')
  end

  it 'never serves gems installed inside the published root' do
    expect(toml).to include('from = "/vendor"', 'from = "/vendor/*"')
  end
end
