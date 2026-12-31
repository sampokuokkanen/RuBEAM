# A class with a `send` of its own that changes it: the others' send is still Object's
class Funcs
  def send(name, *args)
    @last = name
    [name, args]
  end
  attr_reader :last
end

class Item
  attr_accessor :size
  attr_reader :list

  def add(x)
    (@list ||= []) << x
    self
  end

  def fill(h)
    h.each { |k, v| send("#{k}=", v) }
    self
  end

  private def hidden = :hidden
end

x = Item.new
x.send("size=", 6)
p x.size
x.send(:add, 1)
x.public_send(:add, 2)
x.__send__(:add, 3)
p x.list, x.send(:hidden)
p Item.new.fill({size: 9}).size
begin
  x.public_send(:hidden)
rescue NoMethodError => e
  puts e.message[0, 31]
end

f = Funcs.new
p f.send("a", 1), f.last

# to a core object
list = [1]
list.send(:push, 2)
list.send(:<<, 3)
list.public_send(:concat, [4, 5])
p list
p list.send(:shift)
p list
list.send(:map!) { |n| n * 2 }
list.send(:delete_if) { |n| n > 8 }
p list
h = {a: 1}
h.send(:[]=, :b, 2)
h.send(:delete, :a)
h.send(:merge!, {c: 3})
p h
s = +"x"
s.send(:<<, "y")
s.send("upcase!")
p s, s.send(:downcase)
p 5.send(:+, 1), Item.send(:new).send(:class)
def grow(a) = (a.send(:push, 0); a)
p grow([1])
