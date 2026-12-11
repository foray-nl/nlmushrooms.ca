#!/usr/bin/env ruby
# frozen_string_literal: true

# Grades which entries in layout/contributors.yml are probably the same person, and who a partial name probably is.
# Writes manifests/contributor-merges.md; changes nothing else. Needs no PDFs.
#
#   ruby scripts/omphalina_merge_suggestions.rb
#
# The score (0-100) is a rule of thumb for ordering the review, not a probability. It starts from how the two names
# compare and is adjusted by evidence from the issues; each row says which rules applied.
require_relative 'omphalina_contributors'

module OmphalinaMerges
  C = OmphalinaContributors
  REPORT = 'manifests/contributor-merges.md'
  GRADES = [[85, 'High'], [60, 'Medium'], [0, 'Low']].freeze

  module_function

  def words(name) = C.plain(name).split
  def initial?(word) = word.size == 1
  def grade(score) = GRADES.find { |min, _| score >= min }.last

  # [score, reason] from the two spellings alone, or nil when they should not be compared.
  def name_match(a, b)
    x, y = [a, b].map { |n| words(n) }
    return [95, 'same letters, spaced differently'] if x.join == y.join

    gx, gy = [x, y].map { |w| w[0...-1] }
    surname = C.distance(x.last, y.last)
    return if gx.empty? || gy.empty? || surname > 2 || (surname == 2 && x.last.size < 7)

    first = [gx[0], gy[0]]
    return [90, 'one has an extra initial or given name'] if surname.zero? && gx != gy && ((gx - gy).empty? || (gy - gx).empty?)
    if first.any? { |w| initial?(w) }
      return unless first[0][0] == first[1][0] && surname <= 1

      return surname.zero? ? [80, 'initial for a given name'] : [60, 'initial, and the surname differs by a letter']
    end
    given = C.distance(*first)
    return [85, 'surname differs by a letter or two'] if given.zero?
    return [given == 1 ? 80 : 65, 'given name spelled slightly differently'] if surname.zero? && given <= 2 && first[0][0] == first[1][0]
    return [40, 'same surname and first letter, possibly a nickname'] if surname.zero? && first[0][0] == first[1][0]

    [45, 'both names differ by a letter'] if surname <= 1 && given <= 1
  end

  # rows: each person's contributions; archive: { issue => people the library record names }.
  def score_pair(from, into, rows, archive, people)
    score, reason = name_match(from['name'], into['name'])
    return unless score

    reasons = [reason]
    adjust = lambda do |points, why|
      score += points
      reasons << "#{why} (#{'+' if points.positive?}#{points})"
    end
    mine = rows.fetch(from['slug'], [])
    theirs = rows.fetch(into['slug'], [])
    issues = mine.map { |r| r['issue'] }.uniq
    named = issues.count { |i| archive.fetch(i, []).include?(into['slug']) && !archive.fetch(i, []).include?(from['slug']) }
    adjust.call((10.0 * named / issues.size).round, "library record names #{into['name']} for #{named} of #{issues.size} of those issues") if named.positive?
    adjust.call(5, 'one spelling is rare, the other common') if mine.size <= 2 && theirs.size >= 5
    together = mine.any? { |r| r['title'] && theirs.any? { |t| t['issue'] == r['issue'] && t['title'] == r['title'] } }
    adjust.call(-60, 'both are named on the same article') if together
    given = words(from['name'])
    if given.size > 1 && initial?(given[0])
      others = people.count { |p| p != from && p != into && words(p['name']).last == given.last && words(p['name'])[0][0] == given[0] && !initial?(words(p['name'])[0]) }
      adjust.call(-30, 'other people share that surname and initial') if others.positive?
    end
    [score.clamp(0, 100), reasons.join('; ')]
  end

  # Keep the fuller spelling; then one used at least three times as often; then the one the library record uses. Where
  # the two differ only in spacing, keep the one with fewer words.
  def keep_order(a, b, rows, listed = {})
    spaced = words(a['name']).join == words(b['name']).join
    used = [a, b].map { |p| rows.fetch(p['slug'], []).size }
    lopsided = used.max >= 3 * [used.min, 1].max
    [a, b].sort_by do |p|
      fullness = words(p['name']).count { |w| !initial?(w) }
      uses = rows.fetch(p['slug'], []).size
      [spaced ? -fullness : fullness, lopsided ? uses : 0, listed.fetch(C.key(p['name']), 0), uses, p['name'].size]
    end
  end

  def pairs(people, rows, archive, listed)
    people.combination(2).filter_map do |a, b|
      from, into = keep_order(a, b, rows, listed)
      score, why = score_pair(from, into, rows, archive, people)
      { score: score, from: from['name'], into: into['name'], times: rows.fetch(from['slug'], []).size, why: why } if score
    end.sort_by { |p| [-p[:score], words(p[:into]).last, p[:from]] }
  end

  # Single names are judged issue by issue: the same word can mean different people in different issues.
  def partials(people, credits, rows, archive)
    known = C.index_of(people)
    loose = credits.flat_map { |issue, list| list.filter_map { |r| [r['name'], issue] unless C.full_name?(r['name']) || known[C.key(r['name'])] } }
    loose.map do |name, issue|
      word = C.plain(name)
      found = people.select { |p| words(p['name']).values_at(0, -1).any? { |w| C.distance(w, word) <= (word.size > 4 ? 1 : 0) } }
      local = found.select { |p| archive.fetch(issue, []).include?(p['slug']) || rows.fetch(p['slug'], []).any? { |r| r['issue'] == issue } }
      pool = local.empty? ? found : local
      best = pool.max_by { |p| rows.fetch(p['slug'], []).size }
      next { score: 0, from: name, issue: issue, into: '', why: 'nobody listed has this name' } unless best

      total = pool.sum { |p| rows.fetch(p['slug'], []).size }
      score = ((local.empty? ? 50 : 90) * rows.fetch(best['slug'], []).size.fdiv([total, 1].max)).round
      why = local.empty? ? "#{pool.size} listed with this name, none seen in this issue" : "#{pool.size} with this name in this issue"
      { score: score, from: name, issue: issue, into: best['name'], why: why }
    end.uniq.sort_by { |p| [-p[:score], p[:from], p[:issue].split('-').map(&:to_i)] }
  end

  def table(head, list)
    "| #{head.join(' | ')} |\n|#{'---|' * head.size}\n" + list.map { |cells| "| #{cells.map { |c| c.to_s.gsub('|', '\\|') }.join(' | ')} |\n" }.join
  end

  def run
    people = C.read(C::PEOPLE)
    known = C.index_of(people)
    credits = C.read(C::CREDITS).transform_values { |list| list.select { |r| r['name'] } }
    rows = credits.flat_map { |i, list| list.map { |r| r.merge('issue' => i) } }.group_by { |r| known[C.key(r['name'])]&.fetch('slug') }
    archive = C.read('layout/omphalina-details.yml').transform_values { |d| d.fetch('contributors', []).filter_map { |n| known[C.key(n)]&.fetch('slug') } }
    listed = C.read('layout/omphalina-details.yml').values.flat_map { |d| d.fetch('contributors', []) }.map { |n| C.key(n) }.tally
    merges = pairs(people, rows, archive, listed)
    loose = partials(people, credits, rows, archive)

    out = +"# Suggested contributor merges\n\nRegenerated by `scripts/omphalina_merge_suggestions.rb`. The score orders the review; it is not a probability. " \
           "High is 85 or more, Medium 60 to 84, Low under 60. Nothing is merged until approved.\n\n## Two entries that may be one person\n\n"
    out << table(%w[# Score Grade Merge Into Times Why], merges.map.with_index(1) { |m, i| ["M#{i}", m[:score], grade(m[:score]), m[:from], m[:into], m[:times], m[:why]] })
    out << "\n## Single names, issue by issue\n\n"
    out << table(['#', 'Score', 'Grade', 'Printed', 'Issue', 'Probably', 'Why'], loose.map.with_index(1) { |m, i| ["P#{i}", m[:score], grade(m[:score]), m[:from], m[:issue], m[:into], m[:why]] })
    File.write(File.join(C::ROOT, REPORT), out)
    puts "#{merges.size} possible merges #{merges.map { |m| grade(m[:score]) }.tally}; #{loose.size} single names #{loose.map { |m| grade(m[:score]) }.tally}"
    0
  end
end

exit(OmphalinaMerges.run) if $PROGRAM_NAME == __FILE__
