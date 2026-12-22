# a hash with a default keeps it in what its changing methods return
module Codes
  plain = Hash.new(:other)
  @plain = plain.merge!("a" => 1)
  block = Hash.new { |_, k| k * 2 }
  @block = block.update("a" => 1)
  def self.plain = @plain
  def self.block = @block
end
p Codes.plain["a"], Codes.plain["z"], Codes.plain.default, Codes.block["z"]
h = Hash.new(:x)
g = h.merge!({ "a" => 1 }, { "b" => 2 })
p g["b"], g["z"], h["z"], g
k = h.keep_if { |_, v| v == 1 }
p k, k["z"], h["z"]
d = Hash.new(5)
d["e"] = {}
r = d.delete("e")
p r, r["z"], d["z"]
s = d.store("q", {})
p s["z"], d["nope"]
