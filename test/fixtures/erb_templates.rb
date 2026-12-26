# ERB: a template compiled while the program runs
require "erb"
puts ERB.new("a <%= 1 + 1 %> b\n<% 3.times do |i| %>x<%= i %> <% end %>\n<%# no %>end <%% %%> é \#{1} \"q\"").result
puts ERB.new("pool: <%= ENV.fetch(\"NOT_SET_HERE\") { 10 } %>\n").result
t = "<ul>\n<% [1, 2].each do |x| %>\n  <li><%= x %></li>\n<% end %>\n</ul>\n"
[nil, "<>", ">"].each { |m| p ERB.new(t, trim_mode: m).result }
p ERB.new("<ul>\n  <%- [1, 2].each do |x| -%>\n  <li><%= x -%></li>\n  <%- end -%>\n</ul>\n", trim_mode: "-").result
p ERB.new("<%= name %> is <%= age %>").result_with_hash(name: "Ann", age: 3)
p ERB.new("<%= name %> is <%= age %>").result_with_hash(name: "Bo", age: 4)
class Page
  def initialize(title) = @title = title
end
ERB.new("<h1><%= @title %> <%= n %></h1>").def_method(Page, "render(n)")
puts Page.new("Hi").render(2), Page.new("Ho").render(3)
begin
  e = ERB.new("one\ntwo\n<% x = 1 %>\n<%= raise ArgumentError, \"line\" %>\n")
  e.filename = "t.erb"
  e.result
rescue ArgumentError => err
  p err.message
end
p ERB.new("").result, ERB.new("<%= nil %>|<%= :a %>|<%== 2 %>".sub("==", "=")).result
p ERB::Util.html_escape("<a>&"), ERB::Util.url_encode("a b/é")
p ERB.new("<% if true %>yes<% else %>no<% end %>").result
p ERB.new("<%=\n  [1,\n   2].sum\n%>\n<%# a\ncomment %>z").result
