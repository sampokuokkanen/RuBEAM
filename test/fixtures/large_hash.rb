# Hashes grown past Values' @big (64) keys by writes are kept as a map with their
# keys' order (Corundum's {:mhash, …}): order, equality and every method as for
# a small one.
h = {}
100.times { |i| h["k#{i}"] = i }
p h.size, h["k3"], h["k99"], h["nope"], h.key?("k20"), h.key?("x")
p h.keys.first(3), h.keys.last(3)
h["k5"] = :changed
h.delete("k6")
h["k6"] = :back
p h.keys.first(7), h.keys.last
p h.fetch("k1"), h.fetch("zz", :default), h.fetch("zz") { |k| "block #{k}" }
calls = 0
p h.fetch("k2", (calls += 1))
p calls
begin
  h.fetch("missing")
rescue KeyError => e
  p e.message
end
small = {}
h.each { |k, v| small[k] = v }
p small == h, h == small, h.eql?(small), h.hash == small.hash
p h.select { |k, v| v.is_a?(Integer) && v > 95 }
p h.map { |k, v| k }.take(4)
p h.to_a.last(2)
p h.count { |k, v| v.is_a?(Integer) && v.even? }
g = h.dup
g["new"] = 1
p h.key?("new"), g.key?("new"), g.size, h.size
h.merge!("k0" => :merged, "extra" => 2)
p h["k0"], h.keys.last
p h.reject { |k, _| k.start_with?("k") }
p h.min_by { |k, v| v.is_a?(Integer) ? v : 100 }
p h.sort_by { |k, _| k }.first(2)
p h.inspect.length
def kw(**opts) = opts.size
p kw(**h.transform_keys(&:to_sym))
p h.to_h { |k, v| [v, k] }.size
h.clear
p h, h.empty?
int = {}
100.times { |i| int[i] = i * i }
p int[1], int[1.0], int.key?(2.0)
env = ENV.to_h
env["CORUNDUM_X"] = "1"
p env["CORUNDUM_X"], env.size > 0
counts = Hash.new(0)
%w(a b c d e f g h i j k l m n o p q r s t u v w x y z aa bb cc dd).each_with_index { |w, i| (i % 3 + 1).times { counts[w] += 1 } }
p counts.size, counts["cc"], counts["none"], counts.keys.last(2), counts.sum { |_, v| v }
