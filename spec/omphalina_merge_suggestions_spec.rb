# frozen_string_literal: true

require_relative '../scripts/omphalina_merge_suggestions'

RSpec.describe OmphalinaMerges do
  def score(a, b) = described_class.name_match(a, b)&.first

  it 'grades name forms' do
    expect(score('Troy Mc Mullin', 'Troy McMullin')).to eq(95)
    expect(score('R. Smith', 'Roger Smith')).to eq(80)
    expect(score('Irja Soar', 'Irja Saar')).to eq(85)
    expect(score('Ted Ahti', 'Teuvo Ahti')).to eq(40)
    expect(score('Joe Blake', 'Zoe Brake')).to eq(45)
  end

  it "keeps the library record's spelling" do
    a, b = ['Machiel Noorldeloos', 'Machiel Noordeloos'].map { |n| { 'name' => n, 'slug' => n } }
    expect(described_class.keep_order(a, b, {}, 'machiel noordeloos' => 2).last).to eq(b)
  end

  it 'does not compare different initials or unrelated names' do
    expect(score('A. Voitk', 'U. Voitk')).to be_nil
    expect(score('Henry Mann', 'Jim Cornish')).to be_nil
  end
end
