# JSON.generate: core values, objects with a #to_json among them, and what it refuses
require "json"
class S < String; end
class T; def to_json(*) = "\"T!\""; end
class U; def to_s = "u"; end
[{"a" => [1, 2.5, nil, true, "é\n\"\\", :sym], b: {1 => 2, nil => 3, 1.5 => 4}}, [], {}, "x", S.new("sub"), [S.new("k")], 1e20, {"t" => T.new}, [U.new], Array.new(40) { |i| i }, Array.new(40) { |i| [i.to_s, {"k#{i}" => i}] }.to_h].each { |v| puts JSON.generate(v), v.to_json }
[Float::NAN, [1.0 / 0], {"a" => "\xff"}].each { |v| begin; JSON.generate(v); rescue => e; puts e.class; end }
puts JSON.pretty_generate({"a" => [1, {"b" => 2}]}), JSON.dump([1, nil]), [1, "a"].to_json
def try
  puts yield
rescue => e
  puts e.class
end
try { JSON.generate(Float::NAN) }
try { JSON.generate([1.0 / 0]) }
try { JSON.generate({"a" => "\xff"}) }
class Quoted; def to_s = "u\"x"; end
class H < Hash; end
class A < Array; end
Pair = Struct.new(:a)
v = {"c" => String, "m" => Comparable, "l" => [T.new, 1, [Quoted.new, {"t" => T.new, sym: :v}]], "s" => Pair.new(1).to_s.size, "n" => nil}
puts JSON.generate(v), JSON.generate([T.new] * 3), JSON.generate({T.new.class => 1, 2 => T.new}), JSON.generate(T.new), JSON.generate(String)
h = H.new; h["a"] = T.new
puts JSON.generate(h), JSON.generate([h, A.new([1, T.new])]), JSON.generate({"r" => (1..2), "x" => 3.0e-9, "big" => 10**30, "t" => Time.at(0).utc})
begin; JSON.generate([T.new, "\xff"]); rescue => e; puts e.class; end
puts JSON.pretty_generate({"a" => T.new, "b" => [String]})
class Key < String; end
puts JSON.generate({Key.new("k") => 1}), JSON.generate({Key.new("k") => Object, 1.5 => nil})
