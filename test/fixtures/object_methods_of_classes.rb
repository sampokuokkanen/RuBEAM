# A method added to Object or Kernel is one of every class and module too
class Object
  def shout = "#{self}!"
  def loud? = quiet? == false
  def quiet? = respond_to?(:hush) ? hush : false
end
module Kernel
  def whisper(x = 1) = "#{self} #{x}"
end
class Foo
  def self.hush = true
end
class Bar < Foo; end
module Mod; end
p Foo.shout, Mod.shout, String.shout, Foo.whisper(2), Mod.whisper
p [Foo, Bar, Mod, String, 1, nil].map { |c| [c.loud?, c.quiet?] }
p [Foo, Mod].map(&:shout), Foo.respond_to?(:shout), Foo.send(:shout), Foo.public_send(:loud?), Mod.method(:shout).call
class Loud
  def self.shout = "own #{super}"
end
class Louder < Loud; end
p Loud.shout, Louder.shout, [Louder, Loud, Foo].map { |x| x.shout }

# (what a class has itself comes first)
class Object
  def name = "an object's name"
  def now = "an object's now"
end
p Foo.name, Time.now.class, Foo.to_s, 5.now, Foo.now, Foo.new.name

# a method at the top of the file is a private one
def hidden = "hidden"
begin
  Foo.hidden
rescue NoMethodError => e
  puts e.class
end
p Foo.respond_to?(:hidden), Foo.respond_to?(:hidden, true), Foo.send(:hidden)
begin
  Foo.unknown
rescue NoMethodError => e
  puts e.message
end
