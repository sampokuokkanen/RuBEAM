# Methods and constants of a class under a condition that the program knows as it runs
class Base
  def who(a = 1, *r, k: 2) = "base #{a} #{r} #{k}"
  def self.made = "base made"
end
class T < Base
  if ENV["DEBUG_X"]
    puts "debugging"
    def dump = "secret state"
  end
  unless ENV["DEBUG_X"]
    def shown = "shown"
    LIMIT = 3
  end
  if ENV["DEBUG_X"]
    X = 3
    def who(a = 1, *r, k: 2) = "third"
    def self.made = "third"
  end
  def late(x) = x + 1 if ENV["HOME"]
end
begin
  T.new.dump
rescue NoMethodError => e
  puts e.class
end
p T.new.who(4, 5, k: 6), T.made, T.new.shown, T::LIMIT, T.new.late(1), T.const_defined?(:X), T.constants
class Q; A = 1; if ENV["HOME"]; B = 1; else; B = 2; end; end
p Q.constants
