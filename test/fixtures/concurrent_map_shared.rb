require "concurrent"
class Cache
  MAP = Concurrent::Map.new
  DEEP = Concurrent::Map.new { |h, k| h.fetch_or_store(k, Concurrent::Map.new) }
  def self.map = @map ||= Concurrent::Map.new
end
def get(m, k) = m.compute_if_absent(k) { puts "make #{k}"; k * 2 }
p get(Cache::MAP, 1), get(Cache::MAP, 1)
p get(Cache.map, 2), get(Cache.map, 2)
p get(Cache::DEEP[:a], 3), get(Cache::DEEP[:a], 3), Cache::DEEP.keys
local = Concurrent::Map.new
def fill(m) = m["x"] = 1
fill(local)
p local["x"], local.size
d = local.dup
d["y"] = 2
p local.keys, d.keys
Cache.map[:local] = local
local["z"] = nil
p Cache.map[:local].keys, local.key?("z"), local.fetch("z", 5), local.fetch("q", 5)
Thread.new { get(Cache::MAP, 9); Cache.map[:t] = 1; local["thread"] = 1 }.join
p get(Cache::MAP, 9), Cache.map[:t], local.keys
p Cache.map.delete(:t), Cache.map.key?(:t), Cache.map.delete(:t)
p local.put_if_absent("x", 4), local.put_if_absent("n", 4), local["n"]
p local.compute("x") { |v| v + 1 }, local.compute_if_present("no") { 1 }, local.merge_pair("x", 1) { |v| v + 5 }
local.each_pair { |k, v| p [k, v] }
p local.values, local.clear.size, local.empty?
