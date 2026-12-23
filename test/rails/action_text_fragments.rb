# ActionText without its models: fragments and their text
require "action_controller"
require "active_record"
require "active_job"
require "action_text"

f = ActionText::Fragment.wrap("<div>Hello <b>you</b><br>there</div>")
p f.to_html, f.to_plain_text
[
  "<h1>Title</h1><p>One</p><p>Two &amp; three</p>",
  "<ul><li>a</li><li>b<ol><li>c</li><li>d</li></ol></li></ul>",
  "<blockquote>Said</blockquote>after",
  "<p>x<script>alert(1)</script></p>"
].each { |html| p ActionText::Fragment.wrap(html).to_plain_text }
g = f.replace("b") { |node| "<i>#{node.text.upcase}</i>" }
p g.to_html, f.to_html
p f.find_all("b").map(&:text)
