# Rack::Headers: names in any case, known and not, and what isn't a text
require "rack"
class Name < String; end
h = Rack::Headers.new
NAMES = ["Content-Type", "content-type", "X-Own-Name", "x-own-name", "ETag", "ÄÖ-Name", "äö-name", "", "X_1", Name.new("Content-Length"), Name.new("X-Sub"), "WWW-Authenticate"]
NAMES.each_with_index do |n, i|
  h[n] = i
  p [n, h.keys.last, h[n], h[n.upcase], h[n.downcase], h.key?(n.upcase), h.fetch(n), h.size]
end
p h.keys, h.keys.all?(&:frozen?), h.values
h.store("X-Stored", 1)
p h["x-stored"], h[:sym], h[nil], h[1], h.key?(:sym), h.delete("x-STORED"), h.key?("x-stored")
p h.dig("CONTENT-type"), h.values_at("Etag", "none"), h.fetch_values("ETAG"), h.slice("ETag", "x_1").to_a, h.except("ETag", "", "X_1").size
p h.merge("X-Merged" => 2, "ETAG" => 9).to_a.last(2), Rack::Headers["A-B" => 1, "a-b" => 2].to_a, h.assoc("Etag")
begin
  h[:sym] = 1
rescue NoMethodError => e
  puts e.class
end

puts "== a response of headers with a default"
headers = Rack::Headers.new("none")
headers["a"] = "1"
made = Rack::Response.new([], 200, headers)
p made["zz"], made.headers, Rack::Response.new("text", 201, Rack::Headers.new.merge("b" => "2")) { |r| r["c"] = r["b"]; r.write("more") }.finish
p Rack::Response.new.finish
begin
  Rack::Response.new([], 200, nil)
rescue => e
  p e.class
end
