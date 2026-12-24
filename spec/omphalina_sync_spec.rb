require 'spec_helper'
require_relative '../scripts/omphalina_sync'

RSpec.describe OmphalinaSync do
  let(:catalogue) { [{ 'volume' => 12, 'year' => 2021, 'issues' => [{ 'issue' => 3 }] }] }
  let(:archive) do
    described_class.archive_issues('items' => [
      { 'itemId' => 1, 'title' => 'Omphalina : newsletter, vol. 14, no. 02 (September 2023)' },
      { 'itemId' => 2, 'title' => 'Omphalina : newsletter, vol. 12, no. 03 (July 2021)' }
    ])
  end

  it 'finds only the issues the catalogue does not list' do
    expect(described_class.missing(archive, catalogue)).to eq([{ id: '1', volume: 14, issue: 2, year: 2023, date: '2023-09' }])
  end

  it "prefers the publisher's PDF linked from the record" do
    record = { 'fields' => [{ 'key' => 'pdf', 'value' => '(58.19MB)--http://dai.mun.ca/PDFs/omphalina/Volume14No2.pdf' }] }
    expect(described_class.pdf_url(record, '5')).to eq('https://dai.mun.ca/PDFs/omphalina/Volume14No2.pdf')
    expect(described_class.pdf_url({}, '5')).to end_with('/id/5/download')
  end

  it 'reads the volume and number printed in the PDF' do
    expect(described_class.printed_number('ISSN | Jan. 2023 • Vol XIV, No. 1 is')).to eq([14, 1])
    expect(described_class.printed_number('Vol. XVII, Issue 2 November 2026')).to eq([17, 2])
    expect(described_class.printed_number('A walk in the woods')).to be_nil
  end

  it 'names a PDF after its volume, issue and month' do
    expect(described_class.pdf_path(17, 1, '2026-09')).to eq('omphalina/volume-17/omphalina-volume-17-issue-1-september-2026.pdf')
    expect(described_class.pdf_path(1, 7, nil)).to eq('omphalina/volume-1/omphalina-volume-1-issue-7.pdf')
  end

  it 'asks again when the archive answers with another collection, and gives up rather than guessing' do
    wrong = { 'items' => [{ 'collectionAlias' => 'newspapers' }] }.to_json
    right = { 'items' => [{ 'collectionAlias' => 'omphalina' }] }.to_json
    allow(described_class).to receive(:get).and_return(wrong, right)
    expect(described_class.archive_list(pause: 0)['items'].size).to eq(1)

    allow(described_class).to receive(:get).and_return(wrong)
    expect { described_class.archive_list(pause: 0) }.to raise_error(/did not return the Omphalina list/)
  end

  it 'dates issues from the archive titles, including day-precision ones' do
    catalogue.first['issues'] = [{ 'issue' => 3 }]
    described_class.fill_dates(catalogue, archive)
    expect(catalogue.first['issues']).to eq([{ 'issue' => 3, 'date' => '2021-07' }])
    older = described_class.archive_issues('items' => [{ 'itemId' => 3, 'title' => 'vol. 03, no. 07 (14 July 2012)' }])
    expect(older.first[:date]).to eq('2012-07')
  end

  it 'tidies the editor and contents from an archive record, keeping hand-written values' do
    record = { 'fields' => [{ 'key' => 'creato', 'value' => 'Voitk, Andrus, 1940-' },
                            { 'key' => 'descri', 'value' => 'Fairy rings / Andrus Voitk -- Mail basket -- Partners' }] }
    expect(described_class.detail({}, record, nil)).to eq('editor' => 'Andrus Voitk', 'contents' => ['Fairy rings, by Andrus Voitk', 'Mail basket'])
    noted = { 'fields' => [{ 'key' => 'descri', 'value' => 'Report / [Greg] Thorn [ie. Greg Thorn] -- Notice [Holiday greetings]' }] }
    expect(described_class.contents_list(noted)).to eq(['Report, by Greg Thorn', 'Notice [Holiday greetings]'])
    expect(described_class.detail({ 'editor' => 'Don Spencer' }, record, nil)['editor']).to eq('Don Spencer')
  end

  it 'adds a new volume newest first and writes the catalogue back' do
    described_class.add_issue(catalogue, archive.first, 'omphalina/volume-14/a.pdf')
    expect(catalogue.first).to include('volume' => 14, 'year' => 2023)
    expect(YAML.safe_load(described_class.catalogue_yaml('', catalogue)).first).to eq(catalogue.first)
  end
end
