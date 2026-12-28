class Hi < Hash
end
class Ar < Array
end
class St < String
end
a = Hi.new
a["a"] = 1
b = Hi.new
b["a"] = 1
p a == a, a == b, a == { "a" => 1 }, { "a" => 1 } == a, a != b, a.eql?(b), a.equal?(a)
x = Ar.new([1])
p x == x, x == Ar.new([1]), x == [1], [1] == x
s = St.new("q")
p s == s, s == St.new("q"), s == "q", "q" == s
def cmp(m, n) = m == n
p cmp(a, a), cmp(a, b), cmp(a, { "a" => 1 }), cmp({ "a" => 1 }, a)
# a class with its own ==, asked when it's on the left
class Loose < Hash
  def ==(other) = other.is_a?(Hash) && size == other.size
end
l = Loose.new
l["z"] = 9
p l == a, a == l, l == {}, l != a
# inside collections
p [a] == [b], [a].include?(b), { k: a } == { k: b }, { k: a } == { k: { "a" => 1 } }, [a, b].index(b)
b["c"] = 2
p a == b, b == a, a == nil, a == 1, a == [["a", 1]]
m = Hi.new
m["a"] = 1
p a.hash == m.hash, a.hash == { "a" => 1 }.hash, { a => 1 }[m], [a, m].uniq.size
p Hash.new(3) == {}, {} == Hash.new(3), Hash.new { 1 } == Hash.new(2)
p({ a: 1, b: [2] }.eql?({ b: [2], a: 1 }), { a: 1 }.eql?({ a: 1.0 }), { a: 1 } == { a: 1.0 }, { a: 1 }.eql?({ a: 1, b: 2 }), { 1 => 2 }.eql?({ 1.0 => 2 }), {}.eql?(nil))
