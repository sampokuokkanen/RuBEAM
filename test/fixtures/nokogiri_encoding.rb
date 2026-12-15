require "nokogiri"
xml = "<?xml version=\"1.0\" encoding=\"Shift_JIS\"?><r><n>\x93\x8c\x8b\x9e</n><n a=\"\x91\xe5\x8d\xe3\">x</n></r>".b
doc = Nokogiri::XML(xml, nil, "Shift_JIS")
puts doc.at_xpath("//n").text, doc.css("n")[1]["a"], doc.root.name
utf = "<?xml version=\"1.0\" encoding=\"Shift_JIS\"?><r><n>東京</n></r>".encode("UTF-8")
puts Nokogiri::XML(utf.encode("Shift_JIS"), nil, "Shift_JIS").at("n").text
html = "<html><body><p>\xa4\xb3\xa4\xf3\xa4\xcb\xa4\xc1\xa4\xcf</p></body></html>".b
puts Nokogiri::HTML(html, nil, "EUC-JP").at_css("p").text
strict = Nokogiri::XML(xml, nil, "Shift_JIS") { |c| c.strict }
puts strict.errors.size, strict.at("n").text
