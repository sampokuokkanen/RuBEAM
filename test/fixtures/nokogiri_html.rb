require "nokogiri"

html = <<~HTML
  <html>
  <head><meta charset="utf-8"><title>News &mdash; Today</title>
  <style>p > a { color: red }</style></head>
  <body class="home">
  <!-- nav -->
  <nav><a href="/" class="active">Home</a> | <a href="/about">About</a></nav>
  <table id="t">
    <tr><th>Name<th>Score
    <tr><td>Ann<td>9
    <tr><td>Bob<td>7
  </table>
  <div class="post" data-id="10"><h2>First</h2><p>Hello <b>world</b> &amp; friends</p></div>
  <div class="post featured" data-id="11"><h2>Second</h2><p>Caf&eacute; &#169; 2024 &#x263A;</p></div>
  <script>var s = "<b>not markup</b>";</script>
  <p>Unclosed <i>italic
  <ul><li>One<li>Two<li>Three</ul>
  <img src="a.png"><input type=checkbox checked>
  </body>
  </html>
HTML

doc = Nokogiri::HTML(html)
p doc.title
p doc.css("nav a").map { |a| [a.text, a["href"], a["class"]] }
p doc.css("#t tr").map { |tr| tr.css("td, th").map(&:text) }
p doc.css("div.post").map { |d| [d["data-id"].to_i, d.at_css("h2").text, d.at_css("p").text] }
p doc.css("div.featured h2").text
p doc.css("div[data-id='10'] b").text
p doc.css("ul li").map(&:text)
p doc.css("li:nth-child(2)").text, doc.css("li:last-child").text
p doc.at_css("script").text
p doc.css("input").first["checked"], doc.css("img").first["src"]
p doc.at_css("body")["class"]
p doc.css("h2 + p").map(&:text)
p doc.css("h2 ~ p").size
p doc.css("div.post").map { |d| d.element_children.map(&:name) }
p doc.xpath("//div[@data-id]").map { |d| d["data-id"] }
p doc.xpath("string(//h2)")
p doc.at_css("div.post p").children.map { |c| c.text? ? "text" : c.name }
p doc.at_css("b").parent.name, doc.at_css("b").ancestors.map(&:name).first(3)
p doc.css("p").size
p doc.at_css("h2").next_element.name
p doc.css(".post").select { |d| d["class"].include?("featured") }.map { |d| d.at_css("h2").text }
p doc.search("h2").map(&:text), doc.at("nav a").text
p doc.at_css("div.post").inner_html
p doc.css("nav a").last.previous_sibling.text
