#!/usr/bin/env ruby
# frozen_string_literal: true

# Finds who contributed what to each Omphalina issue and keeps the list of people. Needs pdftotext (poppler-utils)
# and the real PDFs (git lfs checkout), no network. It writes three files; scripts/build.sh builds the pages from the first two.
# It reads layout/contributor-names.yml for names that mean different people in different issues.
#
#   layout/contributor-credits.yml   one row per contribution (regenerated; do not edit)
#   layout/contributors.yml          the people (yours to edit: names, other spellings, listed: false)
#   manifests/contributors-review.md what needs a person to decide (regenerated)
#
#   ruby scripts/omphalina_contributors.rb
require 'yaml'
require 'json'
require 'fileutils'
require 'open3'

module OmphalinaContributors
  ROOT = File.expand_path('..', __dir__)
  PEOPLE = 'layout/contributors.yml'
  CREDITS = 'layout/contributor-credits.yml'
  REVIEW = 'manifests/contributors-review.md'
  NAMES = 'layout/contributor-names.yml'
  # Small pictures of the credited pages, committed so that building the site does not need the PDFs.
  THUMBNAILS = 'images/omphalina/pages'

  # The longer alternative comes first, or "McCarthy" is cut to "Mc".
  WORD = /\p{Lu}(?:[\p{L}’'\-]*\p{Ll}|\p{Ll}+)/
  # "Maria Voitk", "Henry E. Mann", "TA Loeffler", "Pieter van Heerden"
  NAME = /(?:#{WORD}|[A-Z]{2}\b|(?:\p{Lu}\. ?)+)(?: (?:\p{Lu}\.|van|von|de|der|den|le|la))* #{WORD}(?: #{WORD})?/
  KINDS = { 'photo' => 'photograph', 'photograph' => 'photograph', 'drawing' => 'art', 'illustration' => 'art',
            'painting' => 'art', 'artwork' => 'art', 'cartoon' => 'art' }.freeze
  CREDIT = /\b(?i:(?:(?<all>all)\ )?(?<kind>photograph|photo|drawing|illustration|painting|artwork|cartoon)s?)
            (?i:\s+(?:this\s+page|on\s+this\s+page|above|below|left|right))?
            (?:\s*:\s*|\s+(?i:by|courtesy of|credit:)\s+)
            (?<names>#{NAME}(?:(?:,? and |, | & )#{NAME})*)(?<etal>\s+et al)?/x
  # Words that show a captured "name" is not a person.
  NOT_PEOPLE = /\b(?:The|This|These|That|Foray|Mushroom|Mushrooms|University|Museum|Herbarium|Park|Society|Newfoundland|
                 Labrador|Wikimedia|Commons|Wikipedia|Internet|Courtesy|Figure|Photo|Photos|Left|Right|Above|Below|
                 Note|Notes|Cover|Page|Volume|Issue|January|February|March|April|May|June|July|August|September|
                 October|November|December|Team|Foundation|Commission|National|Collections|Federation|Division|
                 Department|Institute|International|or)\b|\?/x

  module_function

  def read(path) = YAML.safe_load(File.read(File.join(ROOT, path), encoding: 'UTF-8'))

  def plain(text) = text.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, '').downcase.gsub(/[^a-z0-9]+/, ' ').strip

  # Spellings that differ only by accents, capitals or middle initials are the same person.
  def key(name)
    words = plain(name).split
    words.size > 2 ? words.reject.with_index { |w, i| w.size == 1 && i.positive? }.join(' ') : words.join(' ')
  end

  def slug(name) = key(name).tr(' ', '-')

  def full_name?(name) = name.split.size > 1

  def clean(name)
    name.gsub(/\([^)]*\)|\bet al\b\.?|[\[\]]|-internet\b/i, '').sub(/\A\s*(?:by|and|Dr\.?)\s+/i, '').gsub(/\s+/, ' ')
        .sub(/[\s.,;:]+\z/, '').strip
  end

  # "Smith, Roger and Jane Doe" in a byline; anything after "with" or a colon is not an author.
  def names_in(text)
    text.split(/,? and |, | & |; | \[/).map { |n| clean(n) }
        .reject { |n| n.empty? || n.length > 40 || n !~ /\A\p{Lu}/ || n.match?(NOT_PEOPLE) || n.split.size > 4 }
  end

  def byline(entry)
    m = /\A(?<title>.*?),? by (?!with\b)(?<names>[^:]+)\z/.match(entry) or return
    names = names_in(m[:names])
    [m[:title], names] unless names.empty?
  end

  # A credit that wraps ("photo: Henry" / "Mann)") is read as one line.
  def lines(page)
    all = page.lines.map(&:strip)
    all.each_with_index.map do |line, i|
      wraps = line.match?(/\b(?i:photos?|photographs?|drawings?|illustrations?)(?:\s*:|\s+by)(?:\s+#{WORD})?\z/)
      wraps && !line.match?(/\p{Ll}{3}\p{Lu}\p{Ll}+\z/) ? "#{line} #{all[i + 1]}" : line
    end
  end

  # [role, names] for each photo or art credit on one page of text.
  def captions(page)
    lines(page).flat_map do |line|
      line.to_enum(:scan, CREDIT).filter_map do
        m = Regexp.last_match
        next if m[:etal]

        names = names_in(m[:names])
        cover = line[0, m.begin(0)].match?(/\bcover\b/i)
        [cover ? 'cover' : KINDS.fetch(m[:kind].downcase), names, !m[:all].nil?] unless names.empty?
      end
    end
  end

  # The first page after the contents pages that carries both the article's title and an author's surname, or failing
  # that the title near its top; nil when neither is found, so a mere mention of the title is not linked.
  def page_of(title, names, pages)
    wanted = plain(title)[0, 30]
    return if wanted.size < 6

    texts = pages.map { |p| plain(p) }
    surnames = names.map { |n| surnames(n) }
    titled = (3...pages.size).select { |i| texts[i].include?(wanted) }
    # The editor's message names the articles to come; it is not where they start.
    titled.reject! { |i| texts[i].start_with?('message from') } unless wanted.start_with?('message')
    signed = titled.find { |i| surnames.any? { |s| texts[i, 2].join(' ').include?(s) } }
    index = signed || titled.find { |i| texts[i].index(wanted) < 40 }
    index && index + 1
  end

  # Contributions to one issue, with the photo notes that could not be read (role "unread"). Without the PDF (pages
  # nil), authors and editors still come from the contents list; page numbers and captions are kept from `earlier`.
  def issue_credits(detail, pages, earlier = [])
    rows = []
    names_in(detail['editor'].to_s).each { |n| rows << { 'name' => n, 'role' => 'editor' } }
    detail.fetch('contents', []).each do |entry|
      title, names = byline(entry)
      page = title && (pages ? page_of(title, names, pages) : earlier.find { |r| r['title'] == title }&.dig('page'))
      Array(names).each { |n| rows << { 'name' => n, 'role' => 'author', 'title' => title, 'page' => page }.compact }
    end
    return (rows + earlier.reject { |r| %w[author editor].include?(r['role']) }) unless pages

    unread = []
    pages.each_with_index do |page, i|
      captions(page).each do |role, names, blanket|
        names.each { |n| rows << { 'name' => n, 'role' => role, 'page' => i + 1, 'blanket' => blanket || nil }.compact }
      end
      lines(page).each { |l| unread << { 'role' => 'unread', 'page' => i + 1, 'note' => l } if l.match?(/\bphotos?\s*:\s*\S/i) && !l.match?(CREDIT) }
    end
    rows.uniq { |r| [key(r['name']), r['role'], r['page'], r['title']] } + unread
  end

  def downloaded?(pdf) = File.binread(File.join(ROOT, pdf), 4) == '%PDF'

  def thumbnail(issue, page) = "#{THUMBNAILS}/#{issue}/page-#{page}.jpg"

  # Draws the credited pages that have no picture yet and removes pictures nothing refers to.
  def thumbnails(credits, pdfs)
    wanted = credits.flat_map { |issue, list| list.filter_map { |r| [issue, r['page']] if r['name'] && r['page'] } }.uniq
    paths = wanted.map { |issue, page| File.join(ROOT, thumbnail(issue, page)) }
    (Dir.glob(File.join(ROOT, THUMBNAILS, '*', '*.jpg')) - paths).each { |old| File.delete(old) }
    wanted.zip(paths).each do |(issue, page), out|
      next if File.exist?(out) || !downloaded?(pdfs[issue])

      FileUtils.mkdir_p(File.dirname(out))
      system('pdftoppm', '-f', page.to_s, '-l', page.to_s, '-singlefile', '-jpeg', '-jpegopt', 'quality=70', '-scale-to-x', '300',
             '-scale-to-y', '-1', File.join(ROOT, pdfs[issue]), out.delete_suffix('.jpg'), exception: true)
    end
  end

  def pages_of(pdf)
    out, status = Open3.capture2('pdftotext', File.join(ROOT, pdf), '-')
    raise "pdftotext failed on #{pdf}" unless status.success?

    out.scrub.split("\f")
  end

  # { [printed name, issue] => full name }
  def assignments
    return {} unless File.exist?(File.join(ROOT, NAMES))

    read(NAMES).flat_map { |a| a['issues'].map { |i| [[a['printed'], i], a['name']] } }.to_h
  end

  def assign(rows, issue, table)
    rows.map { |r| r['name'] && table[[r['name'], issue]] ? r.merge('name' => table[[r['name'], issue]]) : r }
        .uniq { |r| r['name'] ? [key(r['name']), r['role'], r['page'], r['title']] : r }
  end

  # The most used spelling of each person, preferring full names with accents.
  def preferred(spellings)
    spellings.tally.max_by { |name, n| [full_name?(name) ? 1 : 0, n, name.count('^a-zA-Z '), -name.length] }.first
  end

  def index_of(people)
    people.each_with_object({}) { |p, h| [p['name'], *p['aliases']].each { |n| h[key(n)] = p } }
  end

  # Adds people not yet on the list. Existing entries are never changed, so edits and published addresses stay.
  def add_people(people, names)
    known = index_of(people)
    names.group_by { |n| key(n) }.each do |k, spellings|
      next if known[k] || !full_name?(spellings.first)

      name = preferred(spellings)
      base = slug(name)
      taken = people.map { |p| p['slug'] }
      free = ([base] + (2..99).map { |i| "#{base}-#{i}" }).find { |s| !taken.include?(s) }
      people << { 'name' => name, 'slug' => free, 'aliases' => (spellings.uniq - [name]).sort, 'listed' => true }
      known[k] = people.last
    end
    people.sort_by! { |p| [plain(p['name']).split.last.to_s, plain(p['name'])] }
  end

  def distance(a, b)
    row = (0..b.size).to_a
    a.each_char.with_index(1) do |ca, i|
      prev, row[0] = row[0], i
      b.each_char.with_index(1) { |cb, j| prev, row[j] = row[j], [row[j] + 1, row[j - 1] + 1, prev + (ca == cb ? 0 : 1)].min }
    end
    row.last
  end

  def similar(people)
    people.combination(2).select do |a, b|
      distance(plain(a['name']), plain(b['name'])) <= 2 || initials_of?(a['name'], b['name'])
    end
  end

  # "R. Smith" and "Roger Smith".
  def initials_of?(a, b)
    x, y = [a, b].map { |n| plain(n).split }
    x.last == y.last && [x.first, y.first].min_by(&:size).size == 1 && x.first[0] == y.first[0]
  end

  def surnames(name) = plain(name).split.last

  def review(people, credits, unread, archive)
    known = index_of(people)
    rows = credits.flat_map { |issue, list| list.map { |r| r.merge('issue' => issue) } }
    by_person = rows.group_by { |r| known[key(r['name'])] }
    unmatched = by_person.delete(nil).to_a.group_by { |r| r['name'] }.sort_by { |_, l| -l.size }
    suggest = lambda do |name, issues|
      same = people.select { |p| plain(p['name']).split.include?(plain(name)) }
      local = same.select { |p| issues.any? { |i| archive.fetch(i, []).any? { |n| known[key(n)] == p } } }
      (local.empty? ? same : local).map { |p| p['name'] }.first(3).join(' or ')
    end
    count = ->(list, role) { list.count { |r| r['role'] == role } }
    cell = ->(t) { t.to_s.gsub('|', '\\|') }
    out = +"# Omphalina contributors: review list\n\nRegenerated by `scripts/omphalina_contributors.rb`; edit `#{PEOPLE}`, not this file. "
    out << "#{people.size} people, #{rows.size} contributions from #{credits.size} issues.\n\n"
    out << "How to correct things in `#{PEOPLE}`: add a spelling to a person's `aliases` and delete the duplicate entry; " \
           "set `listed: false` to leave someone off the site.\n\n"
    out << "## 1. Names that are only part of a name\n\nNot assigned to anyone until added as an alias.\n\n| Printed as | Times | Issues | Probably |\n|---|---|---|---|\n"
    unmatched.each do |name, list|
      issues = list.map { |r| r['issue'] }.uniq
      out << "| #{cell.(name)} | #{list.size} | #{issues.first(4).join(', ')} | #{cell.(suggest.(name, issues))} |\n"
    end
    out << "\n## 2. Possibly the same person\n\n"
    similar(people).each { |a, b| out << "- #{a['name']} / #{b['name']}\n" }
    out << "\n## 3. Found only once, in a photo or art caption\n\nCheck these are people and are spelled correctly.\n\n"
    people.each do |p|
      list = by_person.fetch(p, [])
      next unless list.size == 1 && !%w[author editor].include?(list[0]['role'])
      next if archive.values.flatten.any? { |n| known[key(n)] == p }

      out << "- #{p['name']} (issue #{list[0]['issue']}, page #{list[0]['page']})\n"
    end
    out << "\n## 4. Everyone\n\n| Name | Page address | Articles | Photographs | Art | Covers | Issues edited |\n|---|---|---|---|---|---|---|\n"
    people.each do |p|
      list = by_person.fetch(p, [])
      cells = %w[author photograph art cover editor].map { |role| count.(list, role) }
      out << "| #{cell.(p['name'])}#{' (not listed)' unless p['listed']} | `/contributors/#{p['slug']}/` | #{cells.join(' | ')} |\n"
    end
    out << "\n## 5. Photo notes the extractor could not read (#{unread.size})\n\n"
    unread.first(80).each { |issue, page, line| out << "- #{issue}, page #{page}: `#{line.tr('`', "'")[0, 110]}`\n" }
    out
  end

  def credits_yaml(credits)
    "# Generated by scripts/omphalina_contributors.rb from the issue contents and PDFs. Do not edit.\n" +
      credits.map { |k, rows| "#{k.to_json}:\n" + rows.map { |r| "  - { #{r.map { |a, b| "#{a}: #{b.to_json}" }.join(', ')} }\n" }.join }.join
  end

  PEOPLE_HEADER = <<~TEXT
    # Omphalina contributors. Edit freely: the extractor only adds people it has not seen.
    # name: as shown on the site. slug: the page address, /contributors/<slug>/; do not change it once published.
    # aliases: other spellings found in issues. listed: false leaves the person off the site.
    # Optional, only with the person's permission: bio: (a sentence or two) and website: (https://...).
  TEXT

  def people_yaml(people)
    PEOPLE_HEADER + people.map do |p|
      extra = p.except('name', 'slug', 'aliases', 'listed').map { |k, v| "  #{k}: #{v.to_json}\n" }.join
      "- name: #{p['name'].to_json}\n  slug: #{p['slug']}\n  aliases: #{p['aliases'].to_json}\n  listed: #{p['listed']}\n#{extra}"
    end.join
  end

  # Reads every issue whose PDF is here. An issue still held by Git LFS keeps what was read from it before.
  def run
    details = read('layout/omphalina-details.yml')
    pdfs = read('layout/omphalina.yml').flat_map { |v| v['issues'].map { |i| ["#{v['volume']}-#{i['issue']}", i['pdf']] } }.to_h
    earlier = File.exist?(File.join(ROOT, CREDITS)) ? read(CREDITS) : {}
    table = assignments
    credits = pdfs.keys.sort_by { |k| k.split('-').map(&:to_i) }.to_h do |issue|
      here = downloaded?(pdfs[issue])
      raise "#{pdfs[issue]} is not downloaded: run git lfs checkout" unless here || earlier[issue]

      rows = issue_credits(details.fetch(issue, {}), (pages_of(pdfs[issue]) if here), earlier.fetch(issue, []))
      [issue, assign(rows, issue, table)]
    end
    unread = credits.flat_map { |issue, list| list.filter_map { |r| [issue, r['page'], r['note']] if r['role'] == 'unread' } }
    named = credits.transform_values { |list| list.select { |r| r['name'] } }
    archive = details.transform_values { |d| d.fetch('contributors', []) }
    people = File.exist?(File.join(ROOT, PEOPLE)) ? read(PEOPLE) : []
    # The archive's contributor lists fix spellings but name no role, so they add nobody on their own.
    printed = named.values.flatten.map { |r| r['name'] }
    seen = printed.map { |n| key(n) }.uniq
    add_people(people, printed + archive.values.flatten.select { |n| seen.include?(key(n)) })
    File.write(File.join(ROOT, PEOPLE), people_yaml(people))
    File.write(File.join(ROOT, CREDITS), credits_yaml(credits))
    File.write(File.join(ROOT, REVIEW), review(people, named, unread, archive))
    thumbnails(named, pdfs)
    puts "#{people.size} people, #{named.values.sum(&:size)} contributions, #{unread.size} unread photo notes. See #{REVIEW}."
    0
  end
end

exit(OmphalinaContributors.run) if $PROGRAM_NAME == __FILE__
