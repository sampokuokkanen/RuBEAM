# A gem's helper, included by a load hook that's inside `if defined?(ActiveSupport.on_load)`
require "action_view"
require "action_controller"

module Charts
  module Helper
    def chart(name) = content_tag(:div, name, class: "chart")
  end
end

if defined?(ActiveSupport.on_load)
  ActiveSupport.on_load(:action_view) do
    include Charts::Helper
  end
end

view = ActionView::Base.with_empty_template_cache.with_view_paths([])
puts view.chart("sales"), ActionView::Base.include?(Charts::Helper)
puts view.render(inline: "<%= chart('inline') %>")
