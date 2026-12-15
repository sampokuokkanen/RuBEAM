module Greet
  def greet = "hi #{name}"
  def shout = greet.upcase
end

module Util; end unless defined? Util

class << Util
  def twice(x) = x * 2
  alias_method :double, :twice
  LIMIT = 3
  def limit = LIMIT
end

class Base
  attr_reader :name, :secret
  def initialize(name) = (@name = name; @secret = 42)
end

class Person < Base
  include Greet
  undef :secret
  def shout = "#{greet}!"
  alias hello greet
end

pr = Person.new("ann")
p pr.greet, pr.shout, pr.hello, Util.twice(4), Util.double(5), Util.limit
begin
  pr.secret
rescue NoMethodError => e
  puts e.message
end
