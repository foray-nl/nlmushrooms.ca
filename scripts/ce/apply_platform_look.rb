# frozen_string_literal: true

# Sets what a seed packet cannot carry on an imported platform. Safe to run again.
#   PLATFORM=<identifier> bin/rails runner <path>/apply_platform_look.rb   (LOOK_DIR overrides where the data files are)
data = ENV.fetch('LOOK_DIR', File.join(__dir__, 'data'))
platform = BetterTogether::Platform.find_by!(identifier: ENV.fetch('PLATFORM'))
Current.platform = platform

platform.theme = JSON.parse(File.read(File.join(data, 'platform_theme.json'))).fetch('theme')
platform.css_block_attributes = { content_en: File.read(File.join(data, 'platform.css')) }
# The theme's banner header replaces the earlier hand-written one.
platform.content_slot_blocks_attributes = { header_above: { remove: '1' } }
header = JSON.parse(File.read(File.join(data, 'header.json')))
banner = BetterTogether::Upload.find_by!(platform_id: platform.id, identifier: header.fetch('banner'))
unless platform.header_banner.attached?
  # A copy, so removing the banner never touches the uploaded file.
  platform.header_banner.attach(io: StringIO.new(banner.file.download), filename: banner.file.filename.to_s,
                                content_type: banner.file.content_type)
end
contact = platform.community.contact_detail || platform.community.create_contact_detail!
header.fetch('social').each do |link|
  account = contact.social_media_accounts.find_or_initialize_by(platform_name: link.fetch('platform_name'))
  account.update!(handle: link.fetch('handle'), url: link.fetch('url'), privacy: 'public')
end
platform.save!

# The site's pages credit contributors in their own text, not as a row of names above the title. Set page by page:
# a platform-wide setting would also hide the credits on publications, which have none of their own.
# An earlier version of this script did set it platform-wide, so put the default back.
platform.update!(contributors_display_visibility: 'on')
BetterTogether::Page.where(platform_id: platform.id).find_each do |page|
  page.update!(contributors_display_visibility: 'off') unless page.contributors_display_visibility == 'off'
end

# Hide the engine's default header items: the packet's menu (identifiers "menu-...") replaces them.
area = BetterTogether::NavigationArea.where(platform_id: platform.id).detect { |a| a.identifier.start_with?('platform-header') }
defaults = area.navigation_items.reject { |item| item.identifier.start_with?('menu-') }
defaults.each { |item| item.update_columns(visible: false, updated_at: Time.current) }
area.touch
puts({ platform: platform.identifier, theme: platform.theme.keys.size, menu: area.navigation_items.size - defaults.size,
       hidden_defaults: defaults.size }.to_json)
