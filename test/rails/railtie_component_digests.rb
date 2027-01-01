# ViewComponent: what a component's digest depends on, read in the text of its files, and a component with a `send` of its own
# needs the gem view_component 4.25.0
require "rails"
require "action_controller"
require "action_view"
require "view_component"
ActionController::Base.prepend_view_path(File.join(__dir__, "component_views"))

module UI
  module Other
    module Cards
    end
  end

  module Cards
    class ItemComponent < ViewComponent::Base
      def call = "item"
    end

    class CardComponent < ViewComponent::Base
      def call = render(ItemComponent.new)
    end
  end
end
class BoxComponent < ViewComponent::Base
  erb_template "<b><%= send(:x) %></b>"
  def send(name) = "own #{name}"
end
[UI::Cards::ItemComponent, UI::Cards::CardComponent, BoxComponent].each { |c| ViewComponent::CacheDigest.register(c) }
paths = ActionController::Base.view_paths
{
  nested: "module UI\n  module Cards\n    class CardComponent < ViewComponent::Base\n      def call = render(ItemComponent.new)\n    end\n  end\nend\n",
  after_another: "module UI\n  module Other\n    module Cards\n    end\n  end\n\n  module Cards\n    class CardComponent < ViewComponent::Base\n      def call = render(ItemComponent.new)\n    end\n  end\nend\n",
  unindented: "module UI\nmodule Cards\nclass CardComponent < ViewComponent::Base\ndef call = render(ItemComponent.new)\nend\nend\nend\n",
  word_in_path: %(render "shared/render"\n),
  word_in_partial: %(render partial: "shared/render"\n),
  to_string: %(x = render_to_string(partial: "shared/box")\n),
  long: %(render(\n#{(1..14).map { |i| "  a#{i}: #{i},\n" }.join}  partial: "shared/box"\n)\n),
  commented: %(render(\n  # \) explains an option\n  partial: "shared/box"\n)\n),
  commented_at_once: %(render(# \) explains an option\n  partial: "shared/box"\n)\n),
  comma_commented: %(render "shared/box", # [the box\n  a: "#{1} # {"\ny = { partial: "shared/render" }\n),
  then_a_hash: %(render "shared/box"\ny = { partial: "shared/render" }\n),
  relative: %(render "box_body"\nrender "shared/box"\n),
  component: %(render BoxComponent.new(1)\n),
  missing: %(render widget\n)
}.each do |name, source|
  puts "#{name}: #{ViewComponent::CacheDigest.renders_in(source, "view_component/relative_partial/template", view_paths: paths).inspect}"
end
view = ActionController::Base.new.view_context
puts view.render(BoxComponent.new), view.render(UI::Cards::CardComponent.new)
