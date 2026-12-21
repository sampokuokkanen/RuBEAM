V = "1.2.3.4"
A, B, *C = V.split "."
p A, B, C
*all = [1, 2]
p all
x = "/ab/"
p(x =~ %r%/(.*)/%, $1, 7 % 3)
class Box
  def name= o
    @n = o
  end
  def n = @n
end
b = Box.new
b.name = 3
p b.n
y = 1 if
  true
p y
p `echo hi`, %x(printf b)
