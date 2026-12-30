# Forms a class or module body takes beside plain definitions.

class A
  class << self
    def column = 1
    def other = 2
  end
end
class B < A
  class << self
    undef column
  end
end
p A.column, B.other
begin; B.column; rescue NoMethodError => e; puts e.message; end
module M
  @@h = []
  (@@h << 3)
  @a = 1
  (@a == 1) && (@b = 4)
  def self.h = [@@h, @a, @b]
end
p M.h

class E < StandardError
  ClientError = Class.new(self)
  ServerError = Class.new(self)
  Invalid = Class.new(ServerError)
  class Rate < ServerError
    def x = 1
  end
end
p E::Invalid.ancestors.take(3), E::Rate.new.x, E::ClientError.superclass
begin; raise E::Invalid, "a"; rescue E => e; p e.class, e.message; end

class P
  begin
    Integer("x")
  rescue ArgumentError
    STRICT = false
  else
    STRICT = true
  end
  begin
    Integer("1")
  rescue ArgumentError
    OK = false
  else
    OK = true
  end
  TEST = (ENV["NOPE_TEST"] == "yes")
  if TEST
    SIZE = 3
    def build
      SIZE
    end
  else
    def build
      a = 5
      a + 1
    end
  end
  def self.all = [STRICT, OK, TEST]
end
p P.all, P.new.build

class R
  attr_accessor :errs
  attr_reader :host
  remove_method :host
  def host = @host || "0"
  remove_method :errs=
  def errs=(v)
    @errs = [v]
  end
end
r = R.new
r.errs = 2
p r.host, r.errs

module Outer
  module Far
    class Mid; def hi = 1; end
  end
  Base = defined?(Outer::Nope::Mid) ? Outer::Nope::Mid : Outer::Far::Mid
  class Kid < Base; end
end
p Outer::Kid.new.hi, Outer::Kid.superclass

class W
  def self.mark(x) = (@m ||= []) << x
  def self.marks = @m
  if ENV["PATH"]
    mark :a
    def one = 1
    mark :b
    TWO = 2
  end
  if ENV["NOPE_X"]
    mark :c
  end
end
p W.marks, W.new.one, W::TWO
require "erb"
class X
  include ERB::Escape
  def e(s) = html_escape(s)
end
p X.new.e("<a>")

module Ret
  class Back
    ATTRS = %i[tries base].freeze
    attr_accessor(*ATTRS)
  end
  class Conf
    ALL = (Back::ATTRS + %i[on retry_if]).freeze
    SOME = (ALL - %i[on]).freeze
    attr_accessor(*ALL)
    def initialize = (@tries = 1; @on = 2)
  end
end
c = Ret::Conf.new
c.retry_if = 5
p c.tries, c.on, c.retry_if, c.base, Ret::Conf::SOME

class String
  def constantize = Object.const_get(self)
end
module Conf
  @@parent = "Dad"
  def self.parent = @@parent
end
class Dad; def d = 1; end
class Son < Conf.parent.constantize
  def s = d + 1
end
p Son.new.s, Son.superclass

class T
  FILES = { one: "1.rb", two: "2.rb" }.freeze
  attr_writer(*FILES.keys)
  FILES.each_key do |name|
    define_method(name) do
      ivar = :"@#{name}"
      instance_variable_get(ivar) || instance_variable_set(ivar, "read #{name}")
    end
  end
end
t = T.new
t.two = 5
p t.one, t.two
