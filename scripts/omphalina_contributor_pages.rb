# frozen_string_literal: true

# The contributors index and one page per person, built from layout/contributors.yml (the people) and
# layout/contributor-credits.yml (what they did). Pages live at contributors/ and contributors/<slug>/; they are
# registered here and created from the Omphalina page template. See "Omphalina contributors" in the README.
require 'cgi'
require 'fileutils'
require 'yaml'
require_relative 'omphalina_contributors'

module ApplyLayout
  CONTRIBUTORS_INDEX = 'contributors/index.html'
  # [tab, heading, the roles it lists, singular, plural, what the person is called]
  CONTRIBUTION_TABS = [
    ['articles', 'Articles', %w[author], 'article', 'articles', 'Author'],
    ['photographs', 'Photographs', %w[photograph cover], 'photograph credit', 'photograph credits', 'Photographer'],
    ['artwork', 'Artwork', %w[art], 'artwork credit', 'artwork credits', 'Artist'],
    ['editing', 'Editing', %w[editor], 'issue edited', 'issues edited', 'Editor']
  ].freeze

  module_function

  def contributor_page(person) = "contributors/#{person['slug']}/index.html"

  # { page => [person, rows] } for everyone listed who has a contribution, in the order of the people file.
  def contributors
    @contributors ||= begin
      people = YAML.safe_load_file(File.join(ROOT, OmphalinaContributors::PEOPLE))
      known = OmphalinaContributors.index_of(people)
      rows = YAML.safe_load_file(File.join(ROOT, OmphalinaContributors::CREDITS)).flat_map do |issue, list|
        list.filter_map { |r| r.merge('issue' => issue) if r['name'] }
      end
      by_person = rows.group_by { |r| known[OmphalinaContributors.key(r['name'])] }
      people.select { |p| p['listed'] && by_person[p] }.to_h { |p| [contributor_page(p), [p, by_person[p]]] }
    end
  end

  def contributor_for_name(name)
    @contributor_names ||= OmphalinaContributors.index_of(contributors.values.map(&:first))
    @contributor_names[OmphalinaContributors.key(name)]
  end

  # { "14-2" => [volume, issue] } from the catalogue.
  def issues_by_key
    @issues_by_key ||= omphalina_issues.to_h { |v, i| ["#{v['volume']}-#{i['issue']}", [v, i]] }
  end

  def tab_rows(rows, roles) = rows.select { |r| roles.include?(r['role']) && issues_by_key[r['issue']] }

  # Articles and edited issues are counted one each; a picture credit is one per page it appears on.
  def contribution_counts(rows)
    CONTRIBUTION_TABS.filter_map do |_, _, roles, one, many, _|
      n = tab_rows(rows, roles).size
      "#{n} #{n == 1 ? one : many}" if n.positive?
    end
  end

  def contributor_years(rows)
    years = rows.filter_map { |r| issues_by_key.dig(r['issue'], 1, 'date')&.slice(0, 4) }.minmax
    years.compact.uniq.join(' to ')
  end

  def contributor_entries
    index = { 'file' => CONTRIBUTORS_INDEX, 'name' => 'Contributors', 'parent' => 'omphalina.html', 'schema_type' => 'CollectionPage',
              'description' => 'The writers, photographers, artists and editors of Omphalina, the newsletter of Foray Newfoundland and Labrador, with their work.' }
    [index] + contributors.map do |page, (person, rows)|
      text = "#{person['name']} in Omphalina, the Foray Newfoundland and Labrador newsletter: #{contribution_counts(rows).join(', ')}."
      { 'file' => page, 'name' => person['name'], 'parent' => CONTRIBUTORS_INDEX, 'schema_type' => 'ProfilePage',
        'description' => text.length > 160 ? "#{text[0, 157].sub(/\W+\w*\z/, '')}..." : text }
    end
  end

  def issue_href(key, page = nil)
    vol, issue = issues_by_key.fetch(key)
    "#{page_href(issue_page(vol['volume'], issue['issue']))}#{"#page-#{page}" if page}"
  end

  def issue_name(key)
    vol, issue = issues_by_key.fetch(key)
    ["Volume #{vol['volume']}, Issue #{issue['issue']}", issue_month(issue)].compact.join(', ')
  end

  def article_item(person, row)
    others = omphalina_details.dig(row['issue'], 'contents').to_a.filter_map { |c| OmphalinaContributors.byline(c) }
                              .find { |title, _| title == row['title'] }.to_a.fetch(1, [])
    @assignments ||= OmphalinaContributors.assignments
    others = others.map { |name| @assignments.fetch([name, row['issue']], name) }
    links = others.filter_map do |name|
      other = contributor_for_name(name)
      next if other == person

      other ? %(<a href="#{page_href(contributor_page(other))}">#{CGI.escapeHTML(other['name'])}</a>) : CGI.escapeHTML(name)
    end
    with = " (with #{links.join(', ')})" unless links.empty?
    %(<li><a href="#{issue_href(row['issue'], row['page'])}">#{CGI.escapeHTML(row['title'])}</a>#{with}<br><span class="issue-meta">#{issue_name(row['issue'])}#{", page #{row['page']}" if row['page']}</span></li>)
  end

  def picture_item(key, rows)
    pages = rows.sort_by { |r| r['page'] }.map do |r|
      %(<a href="#{issue_href(key, r['page'])}">page #{r['page']}</a>#{' (cover)' if r['role'] == 'cover'})
    end
    %(<li><a href="#{issue_href(key)}">#{issue_name(key)}</a>: #{pages.join(', ')}</li>)
  end

  # One list per volume, newest first.
  def contribution_list(person, tab, rows)
    rows.group_by { |r| issues_by_key[r['issue']][0] }.sort_by { |v, _| -v['volume'] }.map do |vol, list|
      list = list.sort_by { |r| [issues_by_key[r['issue']][1]['issue'], r['page'] || 0] }
      items = case tab
              when 'articles' then list.map { |r| article_item(person, r) }
              when 'editing' then list.map { |r| %(<li><a href="#{issue_href(r['issue'])}">#{issue_name(r['issue'])}</a></li>) }
              else list.group_by { |r| r['issue'] }.map { |key, same| picture_item(key, same) }
              end
      %(<h3>#{volume_label(vol)}</h3>\n<ul class="issue-toc">\n#{items.map { |i| "  #{i}\n" }.join}</ul>\n)
    end.join
  end

  def contributor_facts(person, rows)
    roles = CONTRIBUTION_TABS.filter_map { |_, _, r, _, _, called| called unless tab_rows(rows, r).empty? }
    facts = [['Contributed as', roles.join(', ')], ['Years', contributor_years(rows)], ['Contributions', contribution_counts(rows).join(', ')]]
    website = person['website'].to_s
    facts << ['Website', %(<a href="#{CGI.escapeHTML(website)}" rel="noopener noreferrer">#{CGI.escapeHTML(website.sub(%r{\Ahttps?://}, ''))}</a>)] if website.match?(%r{\Ahttps?://})
    items = facts.reject { |_, v| v.empty? }.map { |k, v| "<dt>#{k}</dt><dd>#{v}</dd>" }
    bio = %(<p>#{CGI.escapeHTML(person['bio'])}</p>\n) if person['bio']
    %(#{bio}<dl class="issue-facts">#{items.join}</dl>\n)
  end

  # Written as plain sections; assets/scripts/site.js turns them into Bootstrap tabs and shows the tab list.
  def contribution_tabs(person, rows)
    tabs = CONTRIBUTION_TABS.map { |tab, heading, roles, *| [tab, heading, tab_rows(rows, roles)] }.reject { |t| t[2].empty? }
    buttons = tabs.map.with_index do |(tab, heading, list), i|
      %(    <li class="nav-item" role="presentation"><button type="button" class="nav-link#{' active' if i.zero?}" id="#{tab}-tab" data-bs-toggle="tab" data-bs-target="##{tab}" role="tab" aria-controls="#{tab}" aria-selected="#{i.zero?}">#{heading} (#{list.size})</button></li>\n)
    end
    panes = tabs.map.with_index do |(tab, heading, list), i|
      %(<div class="tab-pane#{' active' if i.zero?}" id="#{tab}" role="tabpanel" aria-labelledby="#{tab}-tab" tabindex="0">\n<h2>#{heading}</h2>\n#{contribution_list(person, tab, list)}</div>\n)
    end
    %(<div class="contributions" data-contributions>\n  <ul class="nav nav-tabs" role="tablist" hidden>\n#{buttons.join}  </ul>\n  <div>\n#{panes.join}  </div>\n</div>\n)
  end

  def contributor_body(person, rows)
    [
      %(<h1>#{CGI.escapeHTML(person['name'])}</h1>\n),
      contributor_facts(person, rows),
      contribution_tabs(person, rows),
      %(<p><a href="#{page_href(CONTRIBUTORS_INDEX)}">All contributors</a></p>\n)
    ].join
  end

  def surname_letter(name) = OmphalinaContributors.surnames(name)[0].upcase

  def contributors_body
    groups = contributors.values.group_by { |p, _| surname_letter(p['name']) }.sort
    jump = groups.map { |l, _| %(<a href="#{page_href(CONTRIBUTORS_INDEX)}#letter-#{l.downcase}">#{l}</a>) }
    sections = groups.map do |letter, list|
      items = list.map do |person, rows|
        %(  <li><a href="#{page_href(contributor_page(person))}">#{CGI.escapeHTML(person['name'])}</a> <span class="issue-meta">#{contribution_counts(rows).join(', ')}</span></li>\n)
      end
      %(<h2 id="letter-#{letter.downcase}">#{letter}</h2>\n<ul class="issue-toc">\n#{items.join}</ul>\n)
    end
    [
      %(<h1>Omphalina Contributors</h1>\n),
      %(<p>The #{contributors.size} people who have written, photographed, drawn or edited for Omphalina, by family name. These lists are compiled automatically from the issues; please <a href="contacts.html">tell us</a> about mistakes, or if you would rather not be listed.</p>\n),
      %(<p class="contributor-letters">#{jump.join(' ')}</p>\n),
      sections.join
    ].join
  end

  def contributor_content(page)
    return contributors_body if page == CONTRIBUTORS_INDEX

    person, rows = contributors[page]
    person ? contributor_body(person, rows) : ''
  end

  def generated_pages = omphalina_index.keys + [CONTRIBUTORS_INDEX] + contributors.keys

  # Person pages whose person is no longer listed.
  def stale_contributor_pages
    Dir.glob('contributors/*/index.html', base: ROOT) - contributors.keys
  end

  def remove_stale_contributor_pages
    stale_contributor_pages.each { |page| FileUtils.rm_r(File.join(ROOT, File.dirname(page))) }
  end
end
