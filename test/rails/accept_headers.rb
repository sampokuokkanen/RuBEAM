# Mime::Type.parse: the types an Accept header asks for, asked twice, and after a type came or went
require "action_dispatch"
require "action_dispatch/http/mime_type"

def show(header)
  puts("#{header.inspect}: #{Mime::Type.parse(header).map { |t| [t.to_s, t.symbol] }.inspect}")
rescue => e
  puts "#{header.inspect}: #{e.class} #{e.message}"
end
HEADERS = ["text/html", "application/json", "*/*", "", " ", "text/html;q=0.5", "text/*", "application/*", "nothing/here", "text/x-own",
  "text/vnd.turbo-stream.html, text/html, application/xhtml+xml", "application/json;q=0.3, text/html;q=0.9, */*;q=0.1",
  "text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8", "image/*, text/plain; q=0.2", ", ,text/css", "a,b;q=x"]
2.times { HEADERS.each { |h| show(h) } }
list = Mime::Type.parse("text/html")
list << 1
show("text/html")
Mime::Type.register("text/x-own", :own)
show("text/x-own")
show("text/*")
Mime::Type.unregister(:own)
show("text/x-own")
Mime::Type.register_alias("text/html", :phone)
p Mime::Type.parse("text/html").first == Mime[:html], Mime[:phone].to_s, Mime::Type.parse("application/json").first.equal?(nil)
p Thread.new { Mime::Type.parse("application/json").map(&:symbol) }.value
