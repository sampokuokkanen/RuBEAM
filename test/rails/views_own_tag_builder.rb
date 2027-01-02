# An app with its own way to write a tag: links go through it too
require "action_view"
class ActionView::Helpers::TagHelper::TagBuilder
  alias_method :plain_content_tag_string, :content_tag_string
  def content_tag_string(name, content, options, escape = true)
    plain_content_tag_string(name, content, { "data-own" => "1" }.merge(options || {}), escape)
  end
end
view = ActionView::Base.with_empty_template_cache.with_view_paths([])
2.times { puts view.link_to("x", "/x"), view.link_to("y", "/y", class: "b"), view.content_tag(:p, "z") }
