# Literals and calls written the less usual way.

p((100..) === "b", (3..5) === "b", ("a".."c") === 1, (..5) === "x", (1..2) === nil, (nil..nil) === 3)
p (100..).cover?("b"), (1..5).include?("b"), (1.0..2.0) === "x", ("a"..) === 1, (..."c") === :a
r = [100.., 1..5]
p r.map { |x| x === "q" }, r.map { |x| x === nil }
case "b" when 100.. then p 1 else p 2 end

p 3r, 1/2r, 0.75r, 1_000.5r, 1r + 1, 3r.class
p ?\C-x.ord, ?\C-a, "\C-a\M-a".bytes, ?\ca, "\c?".ord, ?\M-a.bytes
p :x, %'a b', %"c#{1}", %s(a b), [%'x', 1], %q`a`, "a/b" =~ %r`a/b`
p "#{"a/".sub(%r{/+\z}, '')}|#{"it's".gsub("'", %q{', "'", '})}|#{10 % (3)}"

P = Struct.new(:x, :y)
p P.new(1, 2).deconstruct_keys([:x]), P.new(1, 2).deconstruct_keys(nil), P.new(1, 2).respond_to?(:deconstruct_keys)
p P.new(1, 2).deconstruct_keys([:x, :z]), P.new(1,2).deconstruct_keys([:x, :y, :z])
p [1].deconstruct, {a: 1}.deconstruct_keys(nil), {a: 1}.respond_to?(:deconstruct_keys)
E = NoMatchingPatternKeyError.new("m", matchee: {a: 1}, key: :b)
p E.key, E.matchee, E.message

def f(s) = s.gsub(%r{/+}o, "/")
p f("a//b")
x = "a//b"
x.gsub!(/\/+/, "/")
p x
p x.split /\//
p(x =~ /b/)
y = 4
z = 2
p y /z
p y/ z

def Async(x = 1, &b) = b ? b.call(x) : x
Async do |t| p t end
Async { |t| p t }
r = Async 5 do |t| t + 1 end
p r, Async(2), Async(3) { |t| t * 2 }

module M
  def self.Wrap(x = nil) = block_given? ? yield : x
end
M.Wrap do p 1 end
p M::Wrap(4)
puts M::Wrap "s"
while M.Wrap(false) do p 1 end
X = [1]
for a in X do p a end
until X do p 9 end
while !X do p 9 end
p(X)
