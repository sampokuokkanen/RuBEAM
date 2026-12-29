# How deep JSON may go, and documents that are large in other ways
require "json"
def nested(n, inside = "") = "[" * n + inside + "]" * n
def try(source, **opts)
  x = JSON.parse(source, **opts)
  depth = 0
  while x.is_a?(Array) || x.is_a?(Hash)
    depth += 1
    x = x.is_a?(Hash) ? x.values.first : x.first
  end
  depth
rescue JSON::ParserError => e
  "#{e.class}: #{e.message}"
end
p try(nested(100, "1")), try(nested(101)), try(nested(101, "1")), try(nested(102)), try(nested(100_000))
p try("{\"a\":" * 100 + "1" + "}" * 100), try("{\"a\":" * 101 + "1" + "}" * 101)
p try("[[1]]", max_nesting: 1), try("[[1]]", max_nesting: 2), try(nested(500, "1"), max_nesting: false), try(nested(500, "1"), max_nesting: nil), try(nested(500, "1"), max_nesting: 0)
p try("[[[]],[[1]]]", max_nesting: 2), JSON.load(nested(300, "1"), nil, max_nesting: false).flatten, JSON.load(""), JSON.load("[1]")
p JSON::NestingError.ancestors.include?(JSON::ParserError)

# an object of many keys, which keep their order, and keys given twice
many = JSON.parse("{" + (0...50_000).map { |i| "\"k#{i}\":#{i}" }.join(",") + "}")
p many.size, many["k49999"], many.keys.first(3), many.values.last(2)
p JSON.parse('{"a":1,"b":2,"a":3}', allow_duplicate_key: true), JSON.parse('{"a":1,"b":{"c":[1,{"d":null}]}}', symbolize_names: true), JSON.parse("{}"), JSON.parse("[{},[]]")
again = JSON.parse("{" + (0...100).map { |i| "\"k#{i % 60}\":#{i}" }.join(",") + "}", allow_duplicate_key: true)
p again.size, again["k0"], again["k59"], again.keys.last
[{}, { symbolize_names: true }].each do |opts|
  JSON.parse('[{"x":{"a":1,"b":2,"a":3}}]', **opts)
rescue JSON::ParserError => e
  puts e.message.delete_suffix(" at line 1 column 7")
end
