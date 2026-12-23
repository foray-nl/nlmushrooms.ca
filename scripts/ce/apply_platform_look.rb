# frozen_string_literal: true

# Sets what a seed packet cannot carry on an imported platform. Safe to run again.
#   PLATFORM=<identifier> bin/rails runner <path>/apply_platform_look.rb   (LOOK_DIR overrides where the data files are)
data = ENV.fetch('LOOK_DIR', File.join(__dir__, 'data'))
platform = BetterTogether::Platform.find_by!(identifier: ENV.fetch('PLATFORM'))
Current.platform = platform

platform.theme = JSON.parse(File.read(File.join(data, 'platform_theme.json'))).fetch('theme')
platform.css_block_attributes = { content_en: File.read(File.join(data, 'platform.css')) }
platform.content_slot_blocks_attributes = {
  header_above: { type: 'BetterTogether::Content::Html', content_en: File.read(File.join(data, 'header_slot.html')) }
}
# The site credits contributors in each issue's contents, not as a row of names above the title.
platform.contributors_display_visibility = 'off'
platform.save!

# Hide the engine's default header items: the packet's menu (identifiers "menu-...") replaces them.
area = BetterTogether::NavigationArea.where(platform_id: platform.id).detect { |a| a.identifier.start_with?('platform-header') }
defaults = area.navigation_items.reject { |item| item.identifier.start_with?('menu-') }
defaults.each { |item| item.update_columns(visible: false, updated_at: Time.current) }
area.touch
puts({ platform: platform.identifier, theme: platform.theme.keys.size, menu: area.navigation_items.size - defaults.size,
       hidden_defaults: defaults.size }.to_json)
