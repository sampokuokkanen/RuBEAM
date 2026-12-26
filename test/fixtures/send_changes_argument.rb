# a method called by a name in a variable changes its argument: on self, a class, a module
module M
  module_function
  def add(s, b) = b << s
  def add2(s, b)
    b << s
    b << "!"
  end
  def a(m, b) = send(m, "x", b)
  def b(m, b)
    send(m, "x", b)
    b
  end
  def c(b)
    [:add, :add2].each { |m| a(m, b) }
    b
  end
  def d(b)
    add("q", b)
    b
  end
  def e(m, b)
    public_send(m, "x", b)
    b
  end
end
class I
  def add(s, b) = b << s
  def a(m, b) = send(m, "x", b)
  def b(m, b)
    send(m, "x", b)
    b
  end
  def c(b)
    [:add].each { |m| a(m, b) }
    b
  end
  def self.add(s, b) = b << s
  def self.b(m, b)
    send(m, "x", b)
    b
  end
  def self.v(m, b)
    x = I.new
    x.send(m, "x", b)
    I.send(m, "y", b)
    M.send(m, "z", b)
    b
  end
end
x = +""; p M.a(:add, x), x
p M.b(:add2, +""), M.c(+""), M.d(+""), M.e(:add, +"")
i = I.new
p i.b(:add, +""), i.c(+""), I.b(:add, +""), I.v(:add, +"")
