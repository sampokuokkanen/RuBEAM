# Tag attributes as Rails writes them: escaping, quotes, boolean attributes
# (string and symbol keys), SafeBuffers, symbols, numbers, nested data:/aria:
# hashes, class lists, odd names and unescaped options.
require "bigdecimal"
require "active_support"
require "active_support/json"
require "action_view"

v = ActionView::Base.empty
p v.content_tag(:td, "x", class: "a", id: 3, title: %q(a "q" <b>))
p v.tag.input(type: "checkbox", checked: true, disabled: false, hidden: "until-found", value: :sym)
p v.tag.input("required" => "yes", "readonly" => nil, selected: "selected", hidden: true)
p v.content_tag(:div, "y", data: { id: 1, name: "n" }, aria: { label: "L" }, class: ["a", "b"])
p v.link_to("post <1> & more", "/posts/1", class: "c")
p v.content_tag(:p, "z", title: "<b>".html_safe, "data-x" => 1.5, nil => 2)
p v.tag.br, v.content_tag(:span, "s", {}), v.content_tag(:span, "s", { "bad name" => 1 })
p v.content_tag(:span, "s", { title: "q\"" }, false), v.content_tag(:span, "s", { title: "<i>" }, false)
p v.tag.div(class: v.token_list("a", b: true, c: false), style: "color: red", "x-y" => "1")
# content of each kind, escaped or not, and a textarea's leading newline
p v.content_tag(:textarea, "t <x>"), v.content_tag(:b, nil), v.content_tag(:b, 42), v.content_tag(:b, :"s<y>")
p v.content_tag(:b, "<i>ok</i>".html_safe), v.content_tag(:b, "<i>raw</i>", nil, false), v.content_tag("b", "   ")
Item = Struct.new(:n) { def to_s = "item <#{n}>" }
p v.content_tag(:li, Item.new(1)), v.link_to(Item.new(2), "/i?a=1&b=2")
