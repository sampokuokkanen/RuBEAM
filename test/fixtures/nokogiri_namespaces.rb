require "nokogiri"
xml = <<~X
  <?xml version="1.0"?>
  <feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/" xmlns:dc="http://purl.org/dc/elements/1.1/">
    <title>Feed</title>
    <entry id="1">
      <title>One</title>
      <dc:creator>Ann</dc:creator>
      <media:thumbnail url="a.png"/>
      <link href="http://x/1" rel="alternate"/>
    </entry>
    <entry id="2">
      <title>Two</title>
      <dc:creator>Bob</dc:creator>
      <x:extra xmlns:x="urn:x" x:flag="yes">e</x:extra>
    </entry>
  </feed>
X
doc = Nokogiri::XML(xml)
p doc.namespaces
p doc.root.namespace&.href, doc.root.namespace&.prefix
p doc.xpath("//xmlns:entry").size, doc.xpath("//entry").size
p doc.xpath("//xmlns:entry/xmlns:title").map(&:text)
p doc.xpath("//dc:creator").map(&:text)
p doc.xpath("//d:creator", "d" => "http://purl.org/dc/elements/1.1/").map(&:text)
p doc.xpath("//a:title", "a" => "http://www.w3.org/2005/Atom").map(&:text)
p doc.at_xpath("//media:thumbnail")["url"]
c = doc.at_xpath("//dc:creator")
p c.name, c.namespace.prefix, c.namespace.href, c.path
p doc.xpath("//xmlns:entry").map { |e| e["id"] }
p doc.css("entry title").map(&:text)
p doc.css("dc|creator", "dc" => "http://purl.org/dc/elements/1.1/").map(&:text)
p doc.at_css("entry")["id"]
ex = doc.at_xpath("//x:extra", "x" => "urn:x")
p ex.name, ex.namespace.href, ex["flag"], ex.attribute_nodes.map(&:name), ex.namespace_definitions.map { |n| [n.prefix, n.href] }
p ex.namespaces
p doc.root.namespace_definitions.map { |n| [n.prefix, n.href] }
p doc.xpath("//*[local-name()='creator']").size, doc.xpath("namespace-uri(//dc:creator)")
p doc.xpath("name(//dc:creator)"), doc.xpath("local-name(//dc:creator)")
p doc.at_xpath("//dc:creator").to_xml
doc.remove_namespaces!
p doc.xpath("//entry").size, doc.xpath("//creator").map(&:text), doc.at_xpath("//creator").name
puts doc.root.children[3].to_xml

doc = Nokogiri::XML(%(<r xmlns:x="urn:x" a="1" x:b="2"><x:i x:k="v">t</x:i><j/></r>))
p doc.xpath("//@*").map { |a| [a.name, a.value] }
p doc.xpath("//@x:b").map(&:value), doc.xpath("//@b").size, doc.xpath("//x:i/@x:k").map(&:value)
p doc.root.attribute_nodes.map { |a| [a.name, a.namespace&.href] }
p doc.root.keys, doc.root["x:b"], doc.root["b"]
begin
  doc.xpath("//nope:i")
rescue Nokogiri::XML::XPath::SyntaxError => e
  p e.class, e.message
end
n = doc.create_element("x:new")
doc.root.add_child(n)
p doc.xpath("//x:new").size, n.name, n.namespace&.href
doc.root.add_child(%(<y:z xmlns:y="urn:y"/>))
p doc.xpath("//y:z", "y" => "urn:y").size, doc.namespaces
plain = Nokogiri::XML("<a><b c='1'/></a>")
p plain.xpath("//b").size, plain.namespaces, plain.at("b").namespace, plain.root.namespace_definitions
puts doc.to_xml
