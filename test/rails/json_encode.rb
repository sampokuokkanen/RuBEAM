# ActiveSupport's JSON of plain values (Corundum encodes them natively) and of others
require "active_support"
require "active_support/json"
require "active_support/core_ext/string/output_safety"
require "active_support/time"
require "active_support/core_ext/hash/indifferent_access"

class Point
  def initialize(x) = @x = x
  def as_json(options = nil) = { x: @x, only: options.nil? ? nil : options.keys }
end

VALUES = [
  nil, true, 1, -2.5, 1e20, 2**70, "a", :b, "", "é 日本 \u{1F600}", "quote \" back \\ tab \t nul \u0000 del \u007f",
  "<b>&amp;</b>", "line\u2028para\u2029end \u2027 \u202a", [], {}, [1, [2, { "a" => [nil] }]],
  { a: 1, "b" => { c: "<" } }, { 1 => 2, nil => 3 }, { "<k>" => 1 },
  Float::NAN, [Float::INFINITY], { x: Point.new(1) }, [Point.new("<")], "safe <i>".html_safe, { s: "x".html_safe }, { "h" => 1, "i" => { "j" => 2.5 } }.with_indifferent_access,
  Time.utc(2026, 1, 2, 3, 4, 5), { t: Date.new(2026, 1, 2) }, 1..3, (1..30).to_h { |i| ["k#{i}", i] }
]

VALUES.each do |v|
  puts ActiveSupport::JSON.encode(v), v.to_json
  puts ActiveSupport::JSON.encode(v, escape: false), ActiveSupport::JSON::Encoding.encode_without_escape(v)
end
p ActiveSupport::JSON.encode({ a: 1, b: 2 }, only: [:a])
begin
  ActiveSupport::JSON.encode("\xff")
rescue => e
  puts e.class
end

ActiveSupport.escape_html_entities_in_json = false
puts ActiveSupport::JSON.encode("<\u2028>")
ActiveSupport.escape_js_separators_in_json = false
puts ActiveSupport::JSON.encode("<\u2028>")
ActiveSupport.escape_html_entities_in_json = true
puts ActiveSupport::JSON.encode("<\u2028>")
