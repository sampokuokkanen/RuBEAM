require "nokogiri"

xml = <<~XML
  <library>
    <book id="1" lang="en"><title>Dune</title><year>1965</year></book>
    <book id="2" lang="fr"><title>L'Étranger</title><year>1942</year></book>
    <book id="3" lang="en"><title>Emma</title><year>1815</year></book>
  </library>
XML

doc = Nokogiri::XML(xml)
p doc.root.name
p doc.xpath("//book").size
p doc.xpath("//book[@lang='en']/title").map(&:text)
p doc.at_xpath("//book[@id='2']/title").text
p doc.xpath("count(//book)")
p doc.xpath("//book/@id").map(&:value)
p doc.css("book[lang=fr] year").text
p doc.css("book").map { |b| [b["id"], b.at_css("title").text, b.at("year").text.to_i] }
b = doc.at_css("book:nth-child(2)")
p b["id"], b.parent.name, b.next_element["id"], b.previous_element["id"]
p b.element_children.map(&:name), b.attributes.transform_values(&:value)
p doc.at_css("title").ancestors.map(&:name)
p doc.css("year").map { |y| y.text.to_i }.sum
puts doc.at_css("book").to_xml

broken = Nokogiri::XML("<a><b>x</a>")
p broken.root.name, broken.errors.empty?, broken.at_css("b").text
begin
  Nokogiri::XML("<a><b></a>") { |config| config.strict }
rescue Nokogiri::XML::SyntaxError => e
  puts "strict raises: #{e.class}"
end
puts Nokogiri::XML("<r><x>1</x><y/></r>").to_xml

html = <<~HTML
  <!DOCTYPE html>
  <html><head><title>Shop &amp; Co</title></head>
  <body>
    <div id="main" class="content wide">
      <h1>Products</h1>
      <ul class="items">
        <li class="item sale"><a href="/a">Apple</a> <span class=price>1.20</span>
        <li class="item"><a href="/b">Banana</a> <span class=price>0.50</span>
        <li class="item sale"><a href="/c">Cherry</a> <span class=price>3.00</span>
      </ul>
      <p>Total items: 3<br>Thanks!
    </div>
  </body></html>
HTML

page = Nokogiri::HTML(html)
p page.title
p page.css("li.item").size
p page.css("li.sale a").map { |a| a["href"] }
p page.css("li").map { |li| [li.at_css("a").text, li.at_css(".price").text.to_f] }
p page.at_css("#main h1").text
p page.css("ul.items > li:first-child a").text
p page.css("li:not(.sale) a").text
p page.at_css("p").text.strip
p page.xpath("//li[contains(@class, 'sale')]/a/text()").map(&:text)
p page.css("a").map(&:text).sort
p page.at_css("div").matches?("div.content"), page.at_css("div").key?("id")
