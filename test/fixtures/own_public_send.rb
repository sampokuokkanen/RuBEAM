# A class's own public_send, and a Ractor of the program's own
class F
  def public_send(name, value)
    @last = :own
    :own
  end
end
n = 1
f = F.new
p f.public_send(:missing, n)
class Chain
  attr_reader :calls
  def initialize = @calls = []
  def public_send(name, *rest) = (@calls << name; super)
  def add(a, b) = a + b
end
c = Chain.new
p c.public_send(:add, 1, 2), c.calls
module Custom
  module Ractor
    def self.make_shareable(x) = x
  end
  def self.run
    a = Ractor.make_shareable([])
    a << 1
  end
end
p Custom.run
class Sent
  attr_reader :calls
  def initialize = @calls = []
  def send(name, *rest)
    @calls << name
    rest.sum
  end
  def self.public_send(*names) = names
end
s = Sent.new
p s.send(:add, 1, 2), s.calls, Sent.public_send(:new, 1), s.public_send(:calls)
# one that ends in Ruby's, whose method changes the object; and without arguments
class Guarded
  attr_reader :log
  def initialize = @log = []
  def public_send(n, *a, &b)
    raise NoMethodError, "no" unless respond_to?(n)
    super
  end
  def add(x) = @log << x
  def log=(x); @log = x; end
end
b = Guarded.new
b.public_send(:add, 1)
b.public_send(:log=, b.log + [2])
p b.log
class GuardedForm
  def initialize = @c = Guarded.new
  def go(h) = h.each { |k, v| @c.public_send(k, v) }
  def log = @c.log
end
f = GuardedForm.new; f.go({add: 5}); p f.log
class Logged
  attr_reader :log
  def initialize = @log = []
  def public_send(n, *a) = (@log << n; super)
  def bump = @log << :bump
end
b = Logged.new
b.public_send(:bump)
p b.log
class Pipe
  attr_reader :out
  def initialize = @out = []
  def send(**m) = @out << m
end
k = Pipe.new
k.send(status: 1)
p k.out
k.send(**{})
p k.out.size
# what isn't a name, and the methods that Ruby's own doesn't look at
class SendsS
  def public_send(name, *) = super
  def x = 1
end
p SendsS.new.public_send(:x)
begin
  SendsS.new.public_send(1)
rescue TypeError => e
  puts e.message
end
class SendsT
  def __send__(*) = :under
  def send(name, *rest) = super
  def x = 2
end
p SendsT.new.send(:x), SendsT.new.__send__(:x)
class SendsU
  def send(name) = super
  def public_send(name) = super
  def method_missing(n, *) = [:mm, n]
  def respond_to_missing?(*) = true
  private def hid = 3
end
p SendsU.new.send(:hid), SendsU.new.send(:nope), SendsU.new.public_send(:hid), SendsU.new.public_send(:nope)
