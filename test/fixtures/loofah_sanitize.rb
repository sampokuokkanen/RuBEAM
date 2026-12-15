require "loofah"

html = <<~H
  <div id="main" style="color: red; background: url(javascript:evil); width: expression(alert(1))">
    <h1 onclick="x()">Title</h1>
    <p>Para with <a href="http://example.com/a?b=1&c=2" target="_self">link</a> and <img src="x.png" onerror="bad()"> image.</p>
    <script>alert("xss")</script><style>body { color: red }</style>
    <iframe src="http://evil"></iframe>
    <ul><li>one</li><li>two &amp; three</li></ul>
    <!-- a comment -->
    <p>Unicode: héllo — “quotes”   end</p>
    <form action="/x"><input type="text" value="v"></form>
    <span data-foo="bar" title="t">span</span>
    <a href="/relative">rel</a> <a href="mailto:a@b.c">mail</a>
    <table><tr><td colspan="2">cell</td></tr></table>
    <svg><circle r="1"></circle></svg>
  </div>
H

%i[strip prune escape whitewash nofollow noopener noreferrer unprintable targetblank newline_block_elements].each do |s|
  puts "== #{s}"
  puts Loofah.html4_fragment(html).scrub!(s).to_s
end

puts "== text"
puts Loofah.html4_fragment(html).text
puts Loofah.html4_fragment(html).to_text
puts Loofah.html4_fragment("<b>a</b> &lt;b&gt;").text(encode_special_chars: false)

puts "== document"
doc = Loofah.html4_document("<html><head><title>T</title></head><body><p onclick=x>hi<script>x</script></p></body></html>")
puts doc.scrub!(:prune).to_html
puts doc.text

puts "== custom"
span2div = Loofah::Scrubber.new do |node|
  node.name = "div" if node.name == "span"
end
puts Loofah.html4_fragment("<span>a</span><p><span>b</span></p>").scrub!(span2div).to_s

class NoComments < Loofah::Scrubber
  def initialize
    @direction = :bottom_up
  end

  def scrub(node)
    node.remove if node.comment?
    CONTINUE
  end
end
puts Loofah.html4_fragment("<p>a<!-- x -->b</p>").scrub!(NoComments.new).to_s

puts "== shortcuts"
puts Loofah.scrub_html4_fragment("<p>x<script>y</script></p>", :strip).to_s
puts Loofah.fragment("<b>bold</b><i onmouseover=x>it</i>").scrub!(:strip).to_s
puts Loofah::HTML5::Scrub.scrub_css("color: red; background: url(http://x); font-weight: bold; foo: bar")
