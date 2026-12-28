# Hash#to_hash is the hash itself, so a subclass keeps its class, and its own methods
class Headers < Hash
  def [](key) = super(key.downcase)
  def []=(key, value)
    super(key.downcase, value)
  end
end

h = Headers.new
h["X-One"] = "1"
same = h.to_hash
p same.class, same["X-ONE"], same == { "x-one" => "1" }
p h.to_h.class, h.to_h["X-ONE"]

def options(**o) = o
p options(**{ a: 1 }.to_hash)
class Plain < Hash; end
k = Plain.new
k[:a] = 1
p options(**k)
p({ b: 2 }.merge(k), [[:z, 1]].to_h.merge(k.to_hash))
p({}.replace(k), { a: 0 }.update(k))
