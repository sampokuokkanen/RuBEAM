require "nokogiri"
doc = Nokogiri::HTML("<html><body><div id='m'><p class='a'>one</p><p>two</p><a href='/x'>link</a></div></body></html>")
doc.css("a").each { |a| a["rel"] = "nofollow" }
puts doc.at_css("a").to_html
para = doc.at_css("p")
para["class"] = "b c"
para.remove_attribute("class")
para["data-x"] = "1"
para.content = "changed <&>"
puts para.to_html
para.name = "span"
doc.at_css("p").remove
div = doc.at_css("#m")
puts div.inner_html
em = doc.create_element("em", "hi", class: "z")
div.add_child(em)
div << "<b>bold</b>"
div.prepend_child("<i>first</i>")
div.at_css("em").add_next_sibling("<u>after</u>")
div.at_css("em").before(Nokogiri::XML::Text.new("txt", doc))
div.at_css("u").replace("<s>repl</s>")
puts div.to_html
div.at_css("s").wrap("<section></section>")
puts div.inner_html
div.inner_html = "<p>fresh</p> text"
puts div.to_html, div.children.size
frag = Nokogiri::HTML::DocumentFragment.parse("<p>x</p><p>y</p>")
puts frag.to_html, frag.children.size, frag.css("p").map(&:text).inspect
doc.at_css("body").add_child(frag)
puts doc.at_css("body").inner_html
doc.at_css("body") << "<span id='s'>s</span>"
c = doc.at_css("span").dup
c["id"] = "dup"
doc.at_css("body") << c
puts doc.css("span").size
doc.css("p").remove
puts doc.at_css("body").to_html
sp = doc.at_css("span")
sp.add_class("k")
sp.add_class("k l")
sp.append_class("k")
sp.remove_class("l")
puts sp.to_html, sp.classes.inspect
sp.children = "<b>new kids</b>"
puts sp.to_html
t = doc.create_text_node("tail")
sp.add_child(t)
sp.add_child(doc.create_text_node(" more"))
puts sp.children.size, sp.text
puts doc.at_css("body").css("span").first.parent.name
x = Nokogiri::XML("<r><a/><b>t</b></r>")
x.root.add_child(x.create_element("c", "z"))
x.at("a")["k"] = "v"
x.at("b").add_previous_sibling(Nokogiri::XML::Comment.new(x, " note "))
puts x.to_xml
p x.xpath("//r/*").map(&:name)
el = x.at("c")
el.unlink
p x.root.children.size, el.parent
x.root.children.first.add_next_sibling(el)
p x.xpath("/r/*").map(&:name), x.xpath("//c/preceding::*").map(&:name), x.at("c").path rescue p $!
n = Nokogiri::XML::Node.new("new", x)
n["a"] = "1"
x.root << n
x.root.first_element_child.swap("<z/>")
puts x.root.to_xml
f2 = x.fragment("<q>1</q><q>2</q>")
p f2.children.map(&:name)
x.root.add_child(f2)
p x.root.children.map(&:name)
p x.at("q").remove.name, x.xpath("//q").size
