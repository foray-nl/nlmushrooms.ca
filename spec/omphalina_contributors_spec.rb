# frozen_string_literal: true

require 'yaml'
require_relative '../scripts/omphalina_contributors'

RSpec.describe OmphalinaContributors do
  def load(path) = YAML.safe_load(File.read(path, encoding: 'UTF-8'))

  it 'reads authors from a contents entry' do
    expect(described_class.byline('Understanding the numbers, by Michael Burzynski, Chris Deduke, and Greg Thorn'))
      .to eq(['Understanding the numbers', ['Michael Burzynski', 'Chris Deduke', 'Greg Thorn']])
    expect(described_class.byline('Boletes: by the numbers')).to be_nil
  end

  it 'reads photo and art credits, including ones that wrap or cover a whole article' do
    page = "Cover: Schizophyllum commune, photo: Andrus Voitk.\nPhotos this page: Roger Smith\n" \
           "on the tundra (photo: Henry\nMann).\nAll photos by Jan Thornhill, unless noted.\nPhoto: Heads et al.,\n"
    expect(described_class.captions(page)).to eq([['cover', ['Andrus Voitk'], false], ['photograph', ['Roger Smith'], false],
                                                  ['photograph', ['Henry Mann'], false], ['photograph', ['Jan Thornhill'], true]])
  end

  it 'reads whole names with inner capitals, and does not join a run-together one to the next line' do
    expect(described_class.captions('Photo: John McCarthy')).to eq([['photograph', ['John McCarthy'], false]])
    expect(described_class.captions("Photo: DarrenJacobs\nGreg Thorn")).to eq([])
  end

  it 'settles a partial name only for the issues listed for it' do
    rows = [{ 'name' => 'Voitk', 'role' => 'author', 'title' => 'A' }, { 'name' => 'Andrus Voitk', 'role' => 'author', 'title' => 'A' }]
    table = { ['Voitk', '1-1'] => 'Andrus Voitk' }
    expect(described_class.assign(rows, '1-1', table).map { |r| r['name'] }).to eq(['Andrus Voitk'])
    expect(described_class.assign(rows, '1-2', table)).to eq(rows)
  end

  it 'does not take organisations for people' do
    expect(described_class.captions('Photo: Parks and Natural Areas Division')).to eq([])
  end

  it 'joins spellings that differ by accents or initials, and never by surname alone' do
    people = [{ 'name' => 'Henry Mann', 'slug' => 'henry-mann', 'aliases' => [], 'listed' => false }]
    described_class.add_people(people, ['Henry E. Mann', 'Mann', 'Phyllis Mann', 'Renee Lebeuf', 'Renée Lebeuf'])
    expect(people.map { |p| p.values_at('name', 'listed') })
      .to eq([['Renée Lebeuf', true], ['Henry Mann', false], ['Phyllis Mann', true]])
  end

  it 'links an article only where it starts, not where its title is mentioned' do
    pages = ['', '', '', 'Message from the editor, who hopes you will not miss Mycena adonis', 'x' * 400, 'Mycena adonis by Jim Cornish']
    expect(described_class.page_of('Mycena adonis', ['Jim Cornish'], pages)).to eq(6)
    expect(described_class.page_of('Mycena adonis', ['Nobody Else'], pages.first(4))).to be_nil
  end

  it 'keeps captions and page numbers for an issue whose PDF is not downloaded' do
    detail = { 'contents' => ['Mycena adonis, by Jim Cornish'] }
    earlier = [{ 'name' => 'Jim Cornish', 'role' => 'author', 'title' => 'Mycena adonis', 'page' => 6 },
               { 'name' => 'Roger Smith', 'role' => 'photograph', 'page' => 7 }]
    expect(described_class.issue_credits(detail, nil, earlier)).to eq(earlier)
  end

  it 'keeps hand-added details about a person' do
    person = { 'name' => 'A B', 'slug' => 'a-b', 'aliases' => [], 'listed' => true, 'bio' => 'Grows: mushrooms' }
    expect(YAML.safe_load(described_class.people_yaml([person]))).to eq([person])
  end

  describe 'the generated files' do
    let(:people) { load(described_class::PEOPLE) }

    it 'gives every person their own address' do
      slugs = people.map { |p| p['slug'] }
      expect(slugs).to all(match(/\A[a-z0-9]+(-[a-z0-9]+)*\z/))
      expect(slugs.uniq).to eq(slugs)
    end

    it 'has a person for every full name credited' do
      known = described_class.index_of(people)
      names = load(described_class::CREDITS).values.flatten.filter_map { |r| r['name'] }.select { |n| described_class.full_name?(n) }
      expect(names.reject { |n| known[described_class.key(n)] }.uniq).to eq([])
    end
  end
end
