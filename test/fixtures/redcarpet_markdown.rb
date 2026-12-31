# The redcarpet gem (shims/redcarpet.rb): every construct and option, and renderers of one's own
require "redcarpet"
require "redcarpet/render_strip"

def show(title, html)
  puts "== #{title}"
  puts html
end

def html(text, extensions = {}, options = {})
  Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(options), extensions).render(text)
end

ALL = {
  no_intra_emphasis: true, tables: true, fenced_code_blocks: true, autolink: true, strikethrough: true, lax_spacing: true,
  superscript: true, underline: true, highlight: true, quote: true, footnotes: true
}

BLOCKS = <<~MD
  # One *emphasised* #
  ##Two
  ####### Seven

  Setext
  ======
  a paragraph above
  Sub
  ---

  A paragraph\twith a tab,  
  a hard break
  and a soft one.

  > quoted
  going on
  > > twice

  > ## in a quote
  >
  > * list

  * one
  * two
      * deep
      * deeper

          code in it
  * three

  1. first

     its second paragraph
  2. second
  10. tenth

      indented <code> & "more"

      \ttab

  ***
  - - -

  | Left | Right | Center | None
  |:-----|------:|:------:|-----
  | 1 | *2* | `3|4 |
  a | b | c | d | e

  ```ruby
  puts "<hi>" # not a header
  ```

  ~~~ { .css  .x }
  a { }
  ~~~

  <div class="x">
  *not* parsed
  </div>

  <!-- a comment -->

  <hr/>

  <ins>open

  text
  ```
  lax fence
  ```
MD

SPANS = <<~MD
  *a* _b_ **c** __d__ ***e*** ___f___ *a **b** c* **a *b* c** snake_case_word * not * ** neither **

  `code` ``a ` b`` ` spaced ` `open &amp; "quoted" ~~gone~~ ==marked== 2^10 x^(a b) ^( ""two""

  \\*escaped\\* \\_ \\\\ \\a \\` &copy; &#169; &nope & < > "

  [a](/url) [b](/url "Title & more") [c](<http://x.y/a b> 'T') [d]( /e(f)g ) [h]() [](/i) [*j*](/k\\)l) [open](/x

  [ref][id] [ID][] [id] [two
  words] [none] [none][at all]

  ![alt *t*](/i.png "T") ![id] ![](x) !! [a](b)

  <http://auto.link/?a=1&b=2> <me@example.com> <mailto:me@example.com> <b>raw</b> <a href="x">y</a> <img src=x> <style>z</style> <3

  [id]: http://ref.example/ "Reference"
  [two words]: <http://two.example>
    (Two)
MD

LINKS = <<~MD
  www.example.com, (www.example.com/a_(b)) http://example.com/a?b=c&d=e. https://x.y/z&quot; ftp://a.b/c; http://localhost:80/
  me.too+x@example.co.jp. a@b, HTTP://X.Y/ xhttp://no javascript://no.no [http://in.a.link](/u) [x [y](/z) http://after.it](/w)
MD

NOTES = <<~MD
  One[^1], two[^b], one again[^1], none[^x].

  [^1]: The first.
  [^b]: The second, with

      a paragraph more and [^c]
  [^c]: * a list
  [^unused]: never shown
MD

show "blocks", html(BLOCKS)
show "blocks, everything on", html(BLOCKS, ALL)
show "blocks, options", html(BLOCKS, ALL.merge(disable_indented_code_blocks: true, space_after_headers: true),
                             { hard_wrap: true, xhtml: true, prettify: true, with_toc_data: true, filter_html: true })
show "spans", html(SPANS)
show "spans, everything on", html(SPANS, ALL)
show "spans, options", html(SPANS, ALL, { xhtml: true, safe_links_only: true, no_images: true, no_styles: true, prettify: true })
show "spans, escaped", html(SPANS, ALL, { escape_html: true, no_links: true })
show "links", html(LINKS, { autolink: true }, { link_attributes: { rel: "nofollow", target: "_blank" } })
show "links, off", html(LINKS)
show "footnotes", html(NOTES, footnotes: true)
show "footnotes, off", html(NOTES)

show "not ASCII", html("# 日本語 と *Ruby*\n\n日本語の**強調**と🎉 [リンク](/日本?q=é)\n\n* é\n* ー\n", {}, { with_toc_data: true })
show "line ends", html("# a\r\n\r\nb\r\nc\r\r* d\r\n\te\n\n```\r\nx\r\n```\r\n", fenced_code_blocks: true)
p ["", "\n", "   \n\n", "\u{feff}", "*", "**", "[", "![", "`", "<", "\\", "&", ">", "#", "|", "-"].map { |text| html(text, ALL) }
puts html("> " * 30 + "deep").scan("<blockquote>").size
puts html("*a " * 2000).size, html("[" * 5000).size

show "table of contents", Redcarpet::Markdown.new(Redcarpet::Render::HTML_TOC).render("## Two\n# One\n### Three <b>x</b>\n```\n# no\n```\n## [Two](/x) & more!\n")
show "two levels of it", Redcarpet::Markdown.new(Redcarpet::Render::HTML_TOC.new(nesting_level: 2)).render("# a\n## b\n### c\n# d\n")
show "safe", Redcarpet::Markdown.new(Redcarpet::Render::Safe, fenced_code_blocks: true).render("<b>x</b> [a](javascript:x) [b](http://b.c)\n\n```js\n'a'/<b>\n```\n")
show "xhtml", Redcarpet::Markdown.new(Redcarpet::Render::XHTML).render("a  \nb\n\n---\n")
show "smarty", Redcarpet::Markdown.new(Redcarpet::Render::SmartyHTML).render("\"It's\" -- 'so' --- they say... 1/2 (c) (tm) `\"x\"`\n")
puts Redcarpet::Render::SmartyPants.render("<p>you're <a>Bob</a>&#39;s ``x'' 3/4ths 1/25 \\\"</p>")
show "plain", Redcarpet::Markdown.new(Redcarpet::Render::StripDown, tables: true).render("# A *b*\n\n[c](/d) ![e](/f) `g`\n\na|b\n-|-\n1|2\n\n* x\n* y\n")

# What a renderer's methods are given, and in what order they're called
class Tracer < Redcarpet::Render::Base
  CALLS = %i[
    block_code block_quote block_html header list list_item paragraph table table_row footnotes footnote_def autolink codespan
    double_emphasis emphasis underline highlight quote image link raw_html triple_emphasis strikethrough superscript footnote_ref entity
  ]
  CALLS.each { |name| define_method(name) { |*args| "{#{name} #{args.map(&:inspect).join(", ")}}" } }
  def table_cell(text, alignment, header) = "{cell #{text} #{alignment.inspect} #{header}}"
  def hrule = "{hrule}"
  def linebreak = "{br}"
  def normal_text(text) = text.tr("a-z", "A-Z")
  def doc_header = "{start}"
  def doc_footer = "{end}"
end
show "calls", Redcarpet::Markdown.new(Tracer, ALL).render("# T\n\na *b* [c](/d) ![e](/f \"g\") &amp; <i>  \n`h` [^1] www.x.y\n\n1. x\n\n---\n\na|b\n:-|-\n1\n\n```\ny\n```\n\n> z\n\n[^1]: n\n")

# nil: a block is left out, and of a span the text is read as it stands
class Own < Redcarpet::Render::HTML
  attr_reader :headers

  def initialize(options = {})
    super(options.merge(hard_wrap: true))
    @headers = []
  end

  def header(text, level)
    @headers << text
    "<h#{level} id=\"h#{@headers.size}\">#{text}</h#{level}>\n"
  end

  def block_code(code, language) = language ? "<pre lang=\"#{language}\">#{code}</pre>\n" : nil
  def link(link, title, content) = link.start_with?("http") ? "<a href=\"#{link}\" title=#{title.inspect}>#{content}</a>" : nil
  def table_cell(content, alignment) = "<td #{alignment}>#{content}</td>"
  def emphasis(text) = nil
  def footnote_ref(number) = "[#{number}]"
  def preprocess(text) = text.gsub("NAME", "*Ruby*")
  def postprocess(html) = "#{html}#{@headers.size} headers"
end
markdown = Redcarpet::Markdown.new(Own.new(no_images: true), tables: true, footnotes: true, fenced_code_blocks: true)
show "of one's own", markdown.render("# NAME\n\n# two\n\n[a](http://b) [c](/d) ![e](f)\nNAME[^1]\n\n    gone\n\n```c\nint\n```\n\na|b\n-:|-\n1|2\n\n[^1]: n\n")
p markdown.renderer.headers

# One object for every thread
SHARED = Redcarpet::Markdown.new(Redcarpet::Render::HTML_TOC, ALL)
puts 8.times.map { |i| Thread.new { SHARED.render("# #{i}\n### x\n") } }.map(&:value)

class Text < String; end
class Subclass < Redcarpet::Render::HTML
  def paragraph(text) = Text.new("[#{text}]")
end
puts Redcarpet::Markdown.new(Subclass).render(Text.new("text of a *subclass*"))

class Wrong < Redcarpet::Render::HTML
  def paragraph(text) = 1
end
[
  -> { Redcarpet::Render::Base.new }, -> { Redcarpet::Markdown.new("x") }, -> { Redcarpet::Markdown.new(Redcarpet::Render::HTML, nil) },
  -> { Redcarpet::Render::HTML.new("x") }, -> { html(nil) }, -> { Redcarpet::Markdown.new(Wrong).render("x") },
  -> { html("[a](b)", {}, { link_attributes: "x" }) }
].each do |call|
  call.call
rescue StandardError => e
  puts "#{e.class}: #{e.message}"
end
puts RedcarpetCompat.new("*a* ~~b~~\nc", :strikethrough, :hard_wrap).to_html
