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
