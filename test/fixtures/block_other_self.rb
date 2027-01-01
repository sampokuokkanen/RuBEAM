# A block in a method, run with another object as self: its ivars and calls are that object's.
require "rubeam/holder" if RUBY_ENGINE == "rubeam"
class Dsl
  def initialize = @x = :dsl
  def run(&b) = instance_exec(&b)
  def ev(&b) = instance_eval(&b)
  def cell = "cell"
end
class User
  def initialize = @x = :user
  def a = Dsl.new.run { self.class }
  def b = Dsl.new.run { @x }
  def c = Dsl.new.run { self.cell }
  def d = Dsl.new.ev { @x }
  def e = Dsl.new.run { cell; @x }
  def f = Dsl.new.instance_exec { @x }
  def g = Dsl.new.run { [1].map { @x } }
end
%i[a b c d e f g].each do |m|
  puts "#{m}: #{(u = User.new; u.send(m)).inspect}"
rescue => e
  puts "#{m}: #{e.class} #{e.message.lines.first}"
end
class Admin < User
  def initialize = @x = :admin
end
class User
  def name = "user"
  def h = Admin.new.instance_exec { [name, @x, self.class] }
  def i = instance_exec { [name, @x] }
  def j = (instance_exec { @x = 5 }; @x)
  def k = Dsl.new.run { |z = 2| [z, @x] }
  def l = Dsl.new.instance_exec(7) { |z| [z, @x] }
  def m = Dsl.new.run(&-> (*) { @x })
  def o = String.class_eval { self }
  def q = Dsl.define_method(:made) { @x }
end
%i[h i j k l m o].each do |m|
  puts "#{m}: #{(u = User.new; u.send(m)).inspect}"
rescue => e
  puts "#{m}: #{e.class} #{e.message.lines.first}"
end
User.new.q
p Dsl.new.made
class H
  include RuBEAM::Holder if RUBY_ENGINE == "rubeam"
  attr_reader :x
  def initialize(x) = @x = x
  def a = (instance_exec { @x = 5 }; @x)
  def b(o) = (o.instance_exec { @x = 7 }; [@x, o.x])
  def c(o) = o.instance_exec { x }
end
h = H.new(1)
p h.a, h.b(H.new(2)), h.c(H.new(3))

class Plain
  def initialize = @x = 1
  def set = (instance_exec { @x = 5 }; @x)
  def eval_set = (instance_eval { @x = 6 }; @x)
  def set_with
    instance_exec(3) { |v| @x = v }
    @x
  end
end
pl = Plain.new
p pl.set, pl.eval_set, pl.set_with
