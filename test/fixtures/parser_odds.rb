# Forms that net/protocol, net/http and rubyzip use.
require "forwardable"

# escaped character literals
p ?\n, ?\s, ?\\, ?\t, ?a, ?\u0041, ?\x41
x = "\tb"
p x[0] == ?\s || x[0] == ?\t
p(true ? 1 : 2)

# a method named with a capital, called with no parentheses
def LOG(msg, n = 1) = puts("log: #{msg} #{n}")
LOG "reading #{1 + 1} bytes"
LOG x.strip, 3
p Integer "12"

# setters and operators, delegated
class Entry
  attr_accessor :comment
  def initialize = @comment = "none"
end

class Zip
  extend Forwardable
  def_delegators :@entry, :comment, :comment=
  def_delegators :@list, :[], :[]=, :size, :<<, :==
  def initialize
    @entry = Entry.new
    @list = [1, 2, 3]
  end
end
z = Zip.new
z.comment = "hi"
z[1] = 20
z << 4
p z.comment, z[1], z[1, 2], z.size, z == [1, 20, 3, 4]

# several values for one target
a = 1, 2
C = "x", *a
z = [1, 2, 3, 4]
z[1..2] = a[1], a[0]
class Pair
  attr_accessor :both
  def initialize(a) = nil
  def self.three(a)
    b = *a, 3
    b
  end
end
q = Pair.new(1)
q.both = 5, 6
d = 7, 8 if a.size == 2
p a, Pair.three(a), C, z, q.both, d, [*a], (e = *a)

# nested targets, and a bare & at the end of a line
a, (b, c), d = 1, [2, 3], 4
p a, b, c, d
_, (_, size) = [:key, ["entry", 12]]
p size
(x, y), *z = [[1, 2], 3, 4]
p x, y, z
q, (r, (s, *t)) = 1, [2, [3, 4, 5]]
p q, r, s, t
p((1 + 2), (3))

def twice(n, by: 2) = yield(n * by)
def passed(n, &)
  twice n, by: 3, &
rescue TypeError => e
  p e.class
end
passed(3) { |n| p n }
passed(nil) { |n| p n + nil } rescue p :no
flags = 6 &
  3
p flags
