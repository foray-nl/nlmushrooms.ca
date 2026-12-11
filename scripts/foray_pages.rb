# frozen_string_literal: true

# One page per foray year, built from layout/forays.yml. Years with a hand-written page (`page`) keep it and get the
# records block through a foray-records region; the others are generated as foray_<year>.html.
require 'cgi'

module ApplyLayout
  FORAY_TEMPLATE = File.join(ROOT, 'layout', 'templates', 'foray-page.html')

  module_function

  def generated_foray?(foray) = !foray['page'] && foray['status'] != 'not_held'
  def foray_file(foray) = foray['page'] || (generated_foray?(foray) ? "foray_#{foray['year']}.html" : nil)
  def foray_record_pages = forays.select { |f| generated_foray?(f) }.map { |f| foray_file(f) }

  def foray_entries
    forays.select { |f| generated_foray?(f) }.map do |f|
      { 'file' => foray_file(f), 'name' => f['name'], 'parent' => 'past_forays.html', 'subnav_hidden' => true,
        'description' => foray_description(f) }
    end
  end

  # Search results cut descriptions at about 160 characters, so a long venue name gives way to the area.
  def foray_description(foray)
    full = describe_foray(foray, [foray['venue'], foray['area']])
    full.length <= 160 ? full : describe_foray(foray, [foray['area']])
  end

  def describe_foray(foray, place)
    text = ["#{foray['name']}: Newfoundland and Labrador mushroom and lichen foray", *place.compact, date_text(foray)&.sub(/\AFrom/, 'from')].compact.join(', ')
    "#{text}.#{' The in-person foray was cancelled.' if foray['status'] == 'cancelled'}"
  end

  # Whether the issue that holds the report lists a species list in its contents.
  def report_has_species_list?(foray)
    vol, issue = report_issue(foray)
    return false unless issue

    contents = omphalina_details.dig("#{vol['volume']}-#{issue['issue']}", 'contents') || []
    contents.any? { |line| line.match?(/species list/i) }
  end

  def new_tab_link(path, text)
    %(<a href="#{pdf_href(path)}" target="_blank" rel="noopener noreferrer">#{CGI.escapeHTML(text)}<span class="visually-hidden"> (opens in a new tab)</span></a>)
  end

  def record_links(foray)
    links = []
    if report_online?(foray)
      note = report_has_species_list?(foray) ? ', which includes the species list' : ''
      links << %(<a href="#{report_href(foray)}">#{report_label(foray)}</a>#{note})
    elsif foray['report']
      links << 'Report not currently online'
    end
    links + (foray['species_lists'] || []).map { |list| new_tab_link(list['file'], "Species list: #{list['area']} (PDF)") }
  end

  def records_block(foray)
    links = record_links(foray)
    body = links.empty? ? %(<p>No report or species list is online for this foray.</p>\n) : %(<ul>\n#{links.map { |l| "  <li>#{l}</li>\n" }.join}</ul>\n)
    %(<div class="foray-records">\n<h2>Foray records</h2>\n#{body}</div>\n)
  end

  # The records block on a hand-written foray page.
  def foray_records(basename)
    foray = foray_for(basename)
    foray ? records_block(foray) : ''
  end

  # The whole content of a generated foray page.
  def foray_page(basename)
    foray = foray_for(basename)
    return '' unless foray

    out = +"<h1>#{CGI.escapeHTML(foray['name'])}</h1>\n"
    out << %(<p class="foray-status">#{STATUS_TEXT[foray['status']]}</p>\n) if STATUS_TEXT[foray['status']]
    place = [foray['venue'], foray['area']].compact.join(', ')
    out << %(<p class="foray-place">#{CGI.escapeHTML(place)}</p>\n) unless place.empty?
    out << %(<p class="foray-dates"><time datetime="#{date_attr(foray)}">#{date_text(foray)}</time></p>\n) if date_text(foray)
    out << %(<p>#{CGI.escapeHTML(foray['blurb'])}</p>\n) if foray['blurb']
    img, alt = card_image(foray.merge('report_image_year' => nil))
    unless img == DEFAULT_CARD['file']
      out << %(<img class="foray-record-image" src="images/forays/#{img}.jpg" alt="#{CGI.escapeHTML(alt)}" width="420" height="544" decoding="async">\n)
    end
    out << records_block(foray)
    out << foray_neighbours(foray)
  end

  def foray_neighbours(foray)
    held = forays.select { |f| foray_file(f) }.reverse
    at = held.index { |f| f['year'] == foray['year'] }
    links = [at.positive? ? held[at - 1] : nil, held[at + 1]].compact.map { |f| %(<a href="#{foray_file(f)}">#{CGI.escapeHTML(f['name'])}</a>) }
    %(<p class="foray-neighbours">#{links.join(' | ')} | <a href="past_forays.html">All past forays</a></p>\n)
  end
end
