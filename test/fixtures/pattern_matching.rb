# case/in, `in` and `=>`.

def f(x)
  case x
  in 0 then :zero
  in 1 | 2 then :few
  in Integer | Float => n if n < 0 then [:neg, n]
  in 3..5 then :mid
  in 100.. then :big
  in ..-1 then :never
  in "a".."c" then :letter
  in /h(.)/ then [:re, $1]
  in :sym | nil then :symnil
  in true then :t
  in -> v { v == 7 } then :seven
  else :other
  end
end
[0, 1, 2, -4, -1.5, 4, 100, "b", "hi", :sym, nil, true, 7, 8, "z", []].each { |x| p f(x) }

def f1(x)
  case x
  in [] then :empty
  in [Integer => a] then [:one, a]
  in [a, [b, *c]] then [:nest, a, b, c]
  in [1, *] then :starts
  in [first, *mid, last] if first == last then [:same, mid]
  in [*, String => s, Symbol => y, *post] then [:find, s, y, post]
  in [_, _, _] then :three
  in Array then :any
  end
end
[[], [1], [1, [2, 3, 4]], [1, 2], [1, 2, 3], [5, 6, 5], [2, "s", :y, 9, 8], [2, 3, 4], [2, 3], ["x"]].each { |x| p f1(x) }
begin
  f1(5)
rescue NoMatchingPatternError => e
  p e.class, e.message
end

def f2(x)
  case x
  in {} then :empty
  in {name: String => n, age: Integer => a} if a >= 18 then [:adult, n, a]
  in {name:, **nil} then [:only, name]
  in {type: :circle, r:} then [:circle, r]
  in {list: [{id:}, *rest]} then [:list, id, rest]
  in {a: 1, **rest} then [:rest, rest]
  in {b: nil} then :bnil
  in {"q r": v} then [:q, v]
  in Hash => h then [:h, h]
  end
end
[{}, {name: "a", age: 20}, {name: "a", age: 2}, {name: "x"}, {type: :circle, r: 2}, {list: [{id: 1, z: 1}, 2, 3]}, {a: 1, c: 2}, {b: nil}, {c: 1}, {"q r": 1}].each { |x| p f2(x) }

case {status: "ok", items: [1, 2]}
in status: "ok", items: [x, *]
  p x
end
case [1, 2, 3]
in a, *r
  p a, r
end
case [1, 2, 3]
in [a, ]
  p a
in [a, *]
  p :star
end
case {k: 1, m: 2}
in k:
  p k
end
case [1, [2]]
in Integer => a, [b]
  p a + b
end

v = 5
def iv = 6
case [5, 6, 7]
in [^v, ^(iv), ^(v + 2)] then p :pinned
end
case {a: 1, b: 1}
in {a:, b: ^a} then p :eq
end

Point = Struct.new(:x, :y)
D = Data.define(:w, :h)
class Own
  attr_reader :a
  def initialize(a) = @a = a
  def deconstruct = [a, a * 2]
  def deconstruct_keys(keys) = (p keys; { a: a, twice: a * 2 })
end
[Point.new(1, 2), D.new(w: 3, h: 4), Own.new(5)].each do |o|
  case o
  in Point(x:, y: 2) then p [:pt, x]
  in Point[a, b] then p [a, b]
  in D(w:, h:) then p [w, h]
  in Own(z:) then p z
  in Own(a, b) then p [a, b]
  end
end
case Own.new(1)
in {a:, **r} then p a, r
end

p [1, "a", :b].select { _1 in String | Symbol }

p((1 in String))
x = {a: 1, b: [1, 2]}
if x in {a: Integer => n}
  p n
end
x => {b: [q, w]}
p q, w
r = (5 in 1..3)
p r
puts "yes" if x in {a: 1} and true
x => {a:}
p a
[[1, 2], [3, 4]].each { |pair| pair => [m, n]; p m + n }

def u
  yield
rescue NoMatchingPatternError => e
  p e.class, e.message
end
u { 1 => String }
u { {a: 1} => {b:} }
u { [1, 2] => [a] }
u { [1, 2] => [a, b, c, *] }
u { 5 => [a] }
u { 5 => {a:} }
u { {a: 1, b: 2} => {a: 1, **nil} }
u { {a: 1} => {} }
u { {a: 1} => {a: 2} }
u { [1, 2, 3] => [*, 5, *] }
u { case 1; in Integer if false; end }
u { case 1; in String; end }
u { case 1; in String; in Symbol; end }
u { 1 => String | Symbol }
begin
  {a: 1} => {b:}
rescue NoMatchingPatternKeyError => e
  p e.key, e.matchee
end

def g(x)
  y = 0
  case x
  in [a, b] then y = a + b
  in {a:} then return a
  in Integer
    y = x
  end
  y
end
p g([1, 2]), g({a: 9}), g(4)
r = case 5
    in Integer then :one_line end
p r
h = {l: [1]}
case h
in {l:}
  l << 2
  p l
end
res = [[:add, 1, 2], [:neg, 5]].map do |op|
  case op
  in [:add, a, b] then a + b
  in [:neg, a] then -a
  end
end
p res
