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

# a branch that has methods only, an else, a module, a class's own methods
class Only
  def save = "checked"
  def self.kind = "plain"
  attr_accessor :name
end
class Only
  if ENV["SKIP_CHECKS"] == "1"
    def save = "unchecked"
    def name = "skipped"
    def name=(v)
      @name = "skipped"
    end
  end
  class << self
    def kind = "skipped" if ENV["SKIP_CHECKS"]
  end
  if ENV["HOME"]
    def home = "yes"
  else
    def home = "no"
  end
  if ENV["NOPE"]
    def size(x) = 1
  elsif ENV["HOME"]
    def size(x) = x
  else
    def size(x) = 3
  end
end
o = Only.new
o.name = "a"
p o.save, o.name, Only.kind, o.home, o.size(2)
module Loud
  def say(x) = x
  if ENV["NOPE"]
    def say(x) = x.upcase
    def shout = 1
  end
end
class Only; include Loud; end
p o.say("a"), Only.new.say("b")
begin
  o.shout
rescue NoMethodError => e
  puts e.class
end
# asked once
class Once
  def self.first? = (@n = (@n || 0) + 1) == 1
  if first?
    puts "setting up"
    LIMIT = 1
    def limit = LIMIT
  end
end
p Once.new.limit
# branches whose methods call their parameters by other names
class Branches
  if ENV["RUBEAM_NOT_SET"]
    def keep(socket, *rest, &block) = [socket, rest, block]
  elsif ENV["HOME"]
    def keep(io, *all, &blk)
      socket = "mine"
      all.each { |rest| io << rest }
      [io, socket, blk&.call]
    end
  else
    def keep(_io, *_all, &_)
    end
  end
  def two(a, b) = a - b
  if ENV["RUBEAM_NOT_SET"]
    def two(b, a) = [a, b]
  end
end
list = []
p Branches.new.keep(list, 1, 2) { 3 }, Branches.new.two(5, 3), list
# what's known when compiling: Ruby's version and StringScanner's
require "strscan"
module Known
  if StringScanner::Version < "1.0.0"
    module Old
      refine(StringScanner) { def check(pattern) = super(pattern) }
    end
    using Old
  end
  if RUBY_VERSION < "3"
    module Older
      refine(String) { def first = self[0] }
    end
    using Older
    def self.which(a, b) = :old
  elsif Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3.10")
    def self.which(a) = a
  end
end
p Known.which(:new), Known.const_defined?(:Old)
# under a condition that's false: a definition after `private`, earlier aliases, the inherited method's own defaults
class Saver
  private def check(x) = "checked #{x}"
  def run = check(1)
  def bar(x) = "bar #{x}"
  alias foo bar
  alias_method :fool, :bar
  attr_reader :size
  alias length size
  def initialize = @size = 4
  if ENV["RUBEAM_NOT_SET"]
    private def check(x) = "skipped"
    def quiet = true
    def foo(x) = 2
    def fool(y) = 2
    def length = 0
    def bar_debug(x) = "debug"
    alias_method :bar, :bar_debug
  end
end
saver = Saver.new
p saver.run, saver.foo(1), saver.fool(2), saver.length, saver.bar(3)
class Given
  def go(a = 5, *more, k: 1, **keys) = [a, more, k, keys]
  def one(r, a = 2, b = a + 1) = [r, a, b]
  def block(a = 1, &b) = b.call(a)
end
class Takes < Given
  if ENV["RUBEAM_NOT_SET"]
    def go(a = 1, *more, k: 2, **keys) = "debug"
    def one(r, a = 0, b = 0) = "debug"
    def block(a = 9, &b) = "debug"
  end
end
t = Takes.new
p t.go, t.go(1, 2, k: 3, z: 4), t.go(k: 7), t.one(1), t.one(1, 5), t.one(1, 5, 6), t.block { |x| x }, t.block(3) { |x| x }
class Keyword
  def k(sock) = [sock, [1].map { |io| io }]
  if ENV["RUBEAM_NOT_SET"]
    def k(io) = io
  end
  if Gem::Version.new(RUBY_VERSION) >= "3.4.0.pre" then def b = 1 else def b = 2 end
end
p Keyword.new.k(5), Keyword.new.b
class Filled < Given
  if ENV["HOME"]
    def one(r, a = []) = (a << r; a.size)
  end
end
list = []
p Filled.new.one(1, list), Filled.new.one(1), list
