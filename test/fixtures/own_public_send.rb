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
