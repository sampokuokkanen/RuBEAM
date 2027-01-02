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

# links, by text, address and attributes
class Shown
  def to_s = "<shown>"
  def to_str = to_s
end
texts = ["a & b", "<b>x</b>".html_safe, :sym, 5, nil, "", " ", 1.5, Shown.new, ["a", "<b>"], false, true]
targets = ["/x", "/x?a=1&b=\"2\"'", "/y&amp;".html_safe, "", "#"]
options = [nil, {}, { class: "a b" }, { "class" => "a", id: "<1>" }, { class: %w[a b], data: { a: 1 } }, { class: { on: true, off: false } }, { href: "/own" }, { "href" => nil },
  { method: :delete }, { "method" => "get", rel: "next" }, { remote: true }, { data: { method: :post, remote: true } }, { title: nil, hidden: true, disabled: false }, { target: "_blank", rel: :noopener },
  { "data-remote" => 1 }, { "a b" => 1 }, { onclick: "f('x')".html_safe }, { class: nil }, { class: "" }, { "class" => "x", class: "y" }]
texts.each { |t| targets.each { |u| puts view.link_to(t, u), view.link_to(t, u, class: "c") } }
options.each do |o|
  before = o.inspect
  puts "#{o}: #{view.link_to("t", "/x", o)} #{view.link_to("t", "/x", o).class} #{o.inspect == before}"
end
puts view.link_to("/x") { "a block" }, view.link_to("/x", class: "k") { "<i>" }
p (view.link_to("t", "/x") << "<&>"), view.link_to("t", "/x").html_safe?, view.link_to("t".freeze, "/x".freeze, { class: "a".freeze }.freeze)

# a view with its own version of what link_to uses
class OwnView < ActionView::Base
  def url_for(options = nil) = "/own#{super}"
  def compiled_method_container = self.class
end
puts OwnView.with_view_paths([]).link_to("a", "/b"), view.link_to("a", "/b")
