# a change by send raises where the same call by name does
def t
  yield
rescue FrozenError => e
  puts e.message
end
a = [1, 2].freeze
t { a.send(:select!) { true } }
t { a.public_send(:push, 3) }
t { "x".freeze.send(:<<, "y") }
p a.send(:select) { |x| x > 1 }, a.send(:size)
b = [1, 2, 3]
b.send(:select!) { |x| x > 1 }
b.send(:push, 4)
m = :reject!
b.send(m) { |x| x == 2 }
p b
t { a.send("push", 2) }
