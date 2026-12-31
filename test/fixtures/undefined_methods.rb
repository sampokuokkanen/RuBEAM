# undef, and undef_method: nobody has the method, from the class it's in on
class Object
  def to_thing = "thing"
end
class R
  undef_method(:to_thing) if method_defined?(:to_thing)
  undef_method(:to_none) if method_defined?(:to_none)
  def go = respond_to?(:to_thing) ? "has" : "no"
  def try = to_thing
end
class S < R; end
p R.new.go, S.new.go, 1.to_thing
begin
  R.new.try
rescue NameError
  puts "raised"
end
begin
  S.new.to_thing
rescue NameError => e
  puts e.class, e.message
end
p S.new.respond_to?(:to_thing), (S.new.send(:to_thing) rescue "raised")
class T
  def a = 1
  def b = 2
  undef a
end
class U < T
  undef_method :b
  def a = 3
end
p T.new.respond_to?(:a), T.new.respond_to?(:b), U.new.respond_to?(:a), U.new.respond_to?(:b), U.new.a
p T.instance_methods(false).sort, U.instance_methods(false), U.new.public_methods(false).sort
%i[a b].each { |m| p((U.new.public_send(m) rescue "none"), (T.new.send(m) rescue "none")) }
class Asks < R
  def method_missing(name, *) = "missing #{name}"
  def respond_to_missing?(...) = false
end
p Asks.new.to_thing
