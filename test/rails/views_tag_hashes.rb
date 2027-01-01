# Attributes given as a Hash (data, aria and others), each kind of value
require "bigdecimal"
require "active_support/all"
require "action_view"
view = ActionView::Base.with_empty_template_cache.with_view_paths([])
values = { a: "x", "b_c" => :sym_bol, c_d_e: 5, d: true, e: false, f: nil, g: 1.5, h: "<&\"'>", i: "<b>&amp;\"".html_safe, j: [1, "2"], k: { a: 1 }, l: "", m: :"q<", n: 10**20, "x y" => 1, "" => 2, "é_ü" => 3, o: BigDecimal("1.50"), p: Time.utc(2026, 1, 2), q: [] }
%i[data aria class style hidden disabled foo].each do |key|
  values.each do |k, v|
    [view.content_tag(:p, "x", { key => { k => v } }), view.tag.br(**{ key => { k => v } }), view.content_tag(:p, "x", { key => { k => v } }, false)].each { |s| puts "#{key} #{k} #{s}" }
  end
  puts view.link_to("a", "/b", key => values.except("x y", ""), id: "z")
  puts view.content_tag(:i, nil, key => {}), view.tag.attributes(key => { one_two: 1, three: nil })
end
puts view.content_tag(:p, "x", "data" => { "user_id" => 1 }, "aria" => { label: "a_b" }, data: { c: 2 })
puts view.link_to("Delete", "/x", method: :delete, data: { turbo_confirm: "Sure?", id: 7 }, class: ["a", { b: true }])
