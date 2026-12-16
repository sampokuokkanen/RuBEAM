# Parser cases found in Rails.
s = "a,b,c"
x = s
  .upcase
  # a comment in the chain
  # and another
  # on two lines
  .split(",")
  .map(&:downcase)
p x

a, b, * = [1, 2, 3, 4]
p [a, b]
first, *, last = [1, 2, 3, 4]
p [first, last]
*, z = [7, 8, 9]
p z

u = "0123456789"
p u[..3], u[...3], u[4..], [1, 2, 3, 4][..1], [1, 2, 3, 4][...-1]
p (..5).include?(3), (..5).include?(6), (..5) === 5
p((..5))
case 3
when ..2 then p :low
when 3.. then p :high
end

def kw(a:, b: 1) = [a, b]
p kw(a:
  5, b: 2)
r = kw(b: 3, a:
  [1,
   2])
p r
h = { k:
  1 }
p h
a = 9
p kw(a:)
p({ a:, b: })

# targets after a splat
a, *b, c = 1, 2, 3, 4
p a, b, c
a, *b, c, d = [1, 2]
p a, b, c, d
*b, c = [1, 2, 3]
p b, c
def ds((x, *y, z)) = [x, y, z]
p ds([1, 2, 3, 4])
[[[1, 2, 3], 9]].each { |(q, *w, e), n| p [q, w, e, n] }
class Iv
  def initialize
    @a, *@b, @c = [1, 2, 3, 4]
  end
  def to_a = [@a, @b, @c]
end
p Iv.new.to_a
o = { a: 1 }
o[:x], *m, o[:y] = 5, 6, 7, 8
p o, m
