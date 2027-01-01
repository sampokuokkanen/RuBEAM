# clone(freeze: …) of core values and objects
[{ a: 1 }, [1, 2], "text", 1..2].each do |x|
  p x.clone(freeze: true) == x, x.freeze.clone(freeze: false) == x, x.clone(freeze: nil) == x
end
h = { a: 1 }.freeze.clone(freeze: false)
h[:b] = 2
p h
s = "abc".freeze.clone(freeze: false)
s << "d"
p s
p 1.clone(freeze: true), :a.clone, nil.clone(freeze: true)
[-> { 1.clone(freeze: false) }, -> { :a.clone(freeze: false) }, -> { nil.clone(freeze: false) }, -> { { a: 1 }.clone(freeze: 1) }].each do |f|
  f.call
rescue ArgumentError => e
  p e.message
end
class Box
  attr_accessor :v
end
b = Box.new
b.v = 1
c = b.clone(freeze: false)
c.v = 2
p b.v, c.v
