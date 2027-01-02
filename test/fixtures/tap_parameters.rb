# `tap` with several parameters: what the block changes in them is changed in the Array
def app = [200, { "a" => 1 }, ["ok"]]
p app.tap { |s, h, b| h["x"] = 1 }
p app.tap { |_, h| h["x"] = 1; h.delete("a") }
p app.tap { |s, h, b| h.update("y" => 2) if s == 200; b << "more" }
p app.tap { |r| r[1]["z"] = 3 }
class Mid
  def initialize(app) = @app = app
  def call(env)
    @app.call(env).tap do |status, headers, body|
      set headers
      headers["status"] = status
    end
  end
  def set(h) = h["set"] ||= 1
end
p Mid.new(->(e) { app }).call({})
s, h, b = app.tap { |s1, h1, b1| h1["n"] = s1; h1 = {} }
p s, h, b
p app.tap { |s1, h1| s1 += 1; h1["s"] = s1 }, app.tap { |s1, h1, b1, none| h1["none"] = none; none = 5 }
p "text".dup.tap { |t, none| t << "!" if none.nil? }, 5.tap { |n, m| n + 1 }, [].tap { |a1, b1| a1 }
p app.tap { |s1, h1| [1].each { |i| h1["in"] = i } }
count = 0
p app.tap { |s1, h1| count += s1; h1["count"] = count }, count
p((begin; app.tap { |s1, h1| raise "no" }; rescue => e; e.message; end))
p [[1, [2]], [3, [4]]].map { |pair| pair.tap { |a1, b1| b1 << a1 } }
def early = app.tap { |s1, h1| return h1 if s1 == 200 }
p early
p [1, 2].tap { |(a1, b1), *| a1 }, [[1, 2], 3].tap { |(a1, b1), c1| c1 }
# `next` ends the block: what was changed until then stays
p app.tap { |s1, h1| h1["before"] = 1; next if s1 == 200; h1["after"] = 1 }
p app.tap { |s1, h1| next if s1 == 404; h1["after"] = 1 }, app.tap { |s1, h1, b1| b1 << "x"; next b1.clear if s1 == 200 }
p app.tap { |s1, h1| h1["a"] = 2; next h1 if s1 == 200; h1 = 5 }, app.tap { |s1, h1| h1["a"] = 2; h1 = {}; h1["b"] = 1; next if s1 == 200; p 1 }
p [1].tap { |r| r << 2; next if r.size == 2; r << 3 }, [1].tap { |r| [5, 6].each { |i| next if i == 5; r << i } }
p [1].tap { |r| i = 0; while i < 3; i += 1; next if i == 2; r << i; end }
p [1].tap { |r| r = [2] }, [1].tap { |r| r << 3; r = r.dup; r << 4 }, [1].tap { |r| r << 3; next if r.size > 1; r = 2 }
# a parameter assigned under a condition, to itself, or an inner block's of the same name: still the object
p [3, 1].tap { |list| list = list.sort if list.size > 9; list << 5 }, [1].tap { |r| r = r.push(2); r << 3 }, [1].tap { |r| r = r.tap { |q| q << 2 }; r << 3 }
p({ a: 1 }.tap { |h2| h2 = {} unless h2; h2[:b] = 2 }, {}.tap { |h2| h2 = h2.merge!(a: 1); h2[:b] = 2 }, { a: 1 }.tap { |h2| h2 ||= {}; h2[:b] = 2 })
p "abc".dup.tap { |t| t = "#{t}!" unless t.size == 3; t << "z" }, [1].tap { |r| r = (r || []); r << 2 }, [1].tap { |r| r += [2]; r << 3 }
p [1].tap { |r| [5].each { |r| r += 1 }; r << 3 }, [1].tap { |r| f = ->(r) { r = 3 }; f.(1); r << 3 }
p [1].tap { |r| r << 1; if r.size == 2; r << 2; r = [9]; end }, app.tap { |s1, h1| h1["x"] = 1; h1, s1 = {}, 5; h1["y"] = 1 }
p app.tap { |s1, h1| h1 = h1.dup if h1.frozen?; h1["x"] = 1 }, [nil].tap { |a1, b1| b1 ||= []; b1 << 1 }
# break, and a block with rescue or ensure
p [1, 2].tap { |a1, b1| break "found" if b1 == 2 }, [1, 2].tap { |a1, b1| break [7, 8, 9] if a1 == 1 }, [1, 2].tap { |a1, b1| break }
r = app.tap do |s1, h1|
  h1["x"] = 1
  raise "no" if s1 == 200
rescue => e
  h1["rescued"] = e.message
ensure
  h1["after"] = 1
end
p r
r = [1].tap do |list|
  list << 2
ensure
  list << 3
end
p r
# &., and what isn't a plain Array
def find(x) = x&.tap { |a1, b1| b1 << a1 }
p find(nil), find([1, [2]])
class Listed < Array; end
x = Listed.new([1, [2]]).tap { |a1, b1| b1 << 1 }
p x, x.class
class Pair
  attr_reader :list
  def initialize(list) = @list = list
  def to_ary = @list
end
p Pair.new([1, 2]).tap { |a1, b1| p a1, b1 }.list, (1..3).tap { |a1, b1| p a1, b1 }, { a: 1 }.tap { |h2, none| h2[:b] = none }
class Stack
  def tap = (yield 1, 2; :own)
end
p Stack.new.tap { |a1, b1| p [a1, b1] }
class Chain
  attr_accessor :n
  def then = (yield 3; :then)
end
p Chain.new.tap { |c| c.n = 1 }.n, Chain.new.tap { |a1, b1| p b1 }.class
# the other ways to write the parameters
p app.tap { |(s1, h1, b1)| h1["x"] = 1 }, app.tap { |s1, h1, *| h1["x"] = 1 }, app.tap { |s1, h1, b1 = nil| h1["x"] = 1; b1 << "b" }
p app.tap { _2["x"] = 1 }, [1].tap { _1 << 2 }, [[1], 2].tap { |a1, | a1 << 2 }
p [[1, [2]], [3]].tap { |(a1, b1), c1| b1 << 4; c1 << b1.size }, [5, [6]].tap { |a1, (b1, c1)| c1 = b1 }
# a splat inside, one optional parameter, an Enumerator, a to_ary that starts with one of its own
p [[1, 2, 3], 4].tap { |(a1, *b1, d1), c1| }, [1, 2, 3].tap { |(a1, *b1, d1)| }, [[1, 2, 3], 4].tap { |(*b1, d1), c1| }
p [1, 2].tap { |a1 = 5| a1 }, [[1]].tap { |a1 = 5| a1 << 2 }, [1, 2].each.tap { |a1, b1| a1 }.to_a
class Node
  attr_accessor :after
  def initialize(n, after) = (@n = n; @after = after)
  def to_ary = [@after, 1]
  def inspect = "N#{@n}"
end
p Node.new(1, Node.new(2, nil)).tap { |a1, b1| b1 }
class Classy
  def self.tap = (yield 8, 9; :cls)
end
p Classy.tap { |a1, b1| p a1, b1 }
# what gives back the object it was called on
class Conf
  def initialize = @l = []
  def add(x) = (@l << x; self)
  def list = @l
end
p Conf.new.tap { |c| c = c.add(1); c.add(2) }.list, "ab".dup.tap { |t| t = +t; t << "c" }, [1].tap { |r| r = Array(r); r << 1 }
p({ a: 1 }.tap { |h2| h2 = h2.to_h; h2[:b] = 1 }, { a: 1 }.tap { |h2| h2 = h2.transform_values!(&:to_s); h2[:b] = 1 })
p [1].tap { |r| r = r.each { |x1| x1 }; r << 2 }, [1].tap { |r| r = case 1 when 1 then r else [] end; r << 2 }
p 5.tap { |n| n = n << 1 }, 5.tap { |n| n <<= 1 }
p [2, 1].tap { |r| r = r.sort; r << 3 }, [1, 2].tap { |r| r = r.sort; r << 3 }, [1].tap { |r| r = r.map { |x1| x1 }; r << 3 }
p Set[1].tap { |s1| s1 = s1.add(2); s1 << 3 }, Set[1].tap { |s1| s1 = s1.merge([2]); s1 << 3 }, { a: 1 }.tap { |h2| h2 = h2.merge({}); h2[:b] = 1 }
# targets, a break in a tap inside, a map that gives self, a splat after next, an own yield_self
p [1].tap { |r| r, other = [r, 9]; r << 2 }, [[1], 2].tap { |a1, b1| a1, b1 = [a1.push(3), b1] }, [1].tap { |r| q, r = (r << 2; 1), 2 }
p [1].tap { |r| begin; r << 2; rescue => r; end; r << 3 }, [1].tap { |r| begin; r << 2; raise "x"; rescue => r; end }
p [1].tap { |r| r << 2; for r in [5, 6]; end }, [1].tap { |r| r << 2; (r, z = 1, 2); z }, [1].tap { |r| case { k: 1 }; in { k: r }; end }
p [[1], 2].tap { |a1, b1| a1 = a1.tap { |q| break [9] }; a1 << 2 }, [[1], 2].tap { |a1, b1| a1 = a1.tap { |q| q << 9 }; a1 << 2 }
class Mapped
  attr_reader :items
  def initialize = @items = []
  def map = self
  def add = @items << 1
  def yield_self = :wrong
end
p Mapped.new.tap { |c| c = c.map; c.add }.items, Mapped.new.tap { |c| }.class, Mapped.new.tap(&:itself).class
p [1].tap { |r| next 0, *[2] }, [1].tap { |r| r << 2; next *r }, [1].tap { |r| next r << 2 }
