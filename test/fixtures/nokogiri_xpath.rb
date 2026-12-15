require "nokogiri"
doc = Nokogiri::XML(<<~XML)
  <inventory>
    <section name="fruit" id="s1">
      <item sku="a1" price="1.5" qty="10">Apple</item>
      <item sku="b2" price="0.25" qty="200">Banana</item>
      <!-- note -->
      <item sku="c3" price="4" qty="0" class="rare red">Cherry</item>
    </section>
    <section name="veg" id="s2">
      <item sku="d4" price="2" qty="5">Daikon</item>
      <item sku="e5" price="3.75" qty="12" class="red">Eggplant</item>
      <group><item sku="f6" price="1" qty="1">Fennel</item></group>
    </section>
    <empty/>
  </inventory>
XML

exprs = [
  "/inventory/section/item", "//item", "//section[@name='veg']/item", "//item[1]", "//item[last()]",
  "(//item)[2]", "(//item)[last()]", "//item[position() < 3]", "//section/item[2]", "//item[@qty > 10]",
  "//item[@price >= 2 and @qty != 0]", "//item[@price < 1 or @sku = 'f6']", "//item[contains(@class, 'red')]",
  "//item[contains(concat(' ', normalize-space(@class), ' '), ' red ')]", "//item[starts-with(@sku, 'c')]",
  "//item[not(@class)]", "//*[@id]", "//section/*", "//section//item", "//group/..", "//item[text()='Banana']",
  "//item[. = 'Daikon']", "//item[string-length(.) > 6]", "//section[count(item) = 3]", "//section[item[@qty = 0]]",
  "//item/@sku", "//section/@name", "//comment()", "//text()[normalize-space()]", "//item[1]/following-sibling::item",
  "//item[last()]/preceding-sibling::item", "//item[@sku='f6']/ancestor::*", "//item[@sku='f6']/ancestor-or-self::section",
  "//section[2]/descendant::item", "//item[@sku='b2']/following::item", "//item[@sku='e5']/preceding::item",
  "//empty | //group", "//section[@id='s1']/item | //section[@id='s2']/item[1]", "/inventory/*[name()='empty']",
  "//item[translate(., 'abcdefghijklmnopqrstuvwxyz', 'ABCDEFGHIJKLMNOPQRSTUVWXYZ') = 'APPLE']",
  "//item[substring(@sku, 2) = '2']", "//item[substring-after(@price, '.') = '5']", "//item[@qty mod 2 = 0]",
  "//item[@price * @qty > 20]", "//item[-@price < -3]", "//*[local-name()='group']", "//item[@sku='a1']/self::item",
  "//section[1]/item[@sku='c3']/preceding-sibling::*[1]", "//item[ancestor::group]",
]
exprs.each do |e|
  r = doc.xpath(e)
  out = r.map { |n| n.is_a?(Nokogiri::XML::Attr) ? "@#{n.name}=#{n.value}" : (n.respond_to?(:element?) && n.element? ? "<#{n.name} #{n['sku'] || n['name']}>" : n.text.strip) }
  puts "#{e} => #{out.join(', ')}"
end

scalars = ["count(//item)", "sum(//item/@qty)", "string(//item[2])", "string(//item/@price)", "number(//item[3]/@price) * 2",
           "boolean(//empty)", "boolean(//nothing)", "concat('a', 'b', //item[1])", "normalize-space('  x   y ')",
           "string-length('héllo')", "round(2.5)", "floor(-1.5)", "ceiling(1.2)", "10 div 4", "7 mod 3", "1 = 1.0",
           "'abc' < 'abd'", "count(//item[@price > 1])", "substring('12345', 1.5, 2.6)", "substring-before('a/b/c', '/')",
           "sum(//item/@price) div count(//item)", "//item[1]/@qty * 3", "name(//section[2])", "string(1 div 0)",
           "number('x') = number('x')", "count(//item) > 5"]
scalars.each { |e| puts "#{e} => #{doc.xpath(e).inspect}" }
s = doc.at_xpath("//section[2]")
p s.xpath("item").map(&:text), s.xpath(".//item").size, s.xpath("../section").size, s.xpath("//item").size, s.xpath("@name").map(&:value), s.at_xpath("item[2]/@qty").value
