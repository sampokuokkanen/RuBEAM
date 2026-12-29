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

# what it changes of its arguments is changed for a class' call and its `super` too
class Object
  def fill(items)
    items << :base
    :ok
  end

  private
  def kept_private = :private
end
class Filler
  def self.fill(items)
    super
    items << :own
    items
  end
end
list = [1]
p Foo.fill(list), list, Filler.fill([]), [Foo, Mod].map { |c| l = []; c.fill(l); l }

# one below `private`
begin
  Foo.kept_private
rescue NoMethodError => e
  puts e.class
end
begin
  Foo.public_send(:kept_private)
rescue NoMethodError => e
  puts e.class
end
p Foo.send(:kept_private), Foo.respond_to?(:kept_private), [Foo, Mod].map { |c| c.send(:kept_private) }

# ivars of Object's methods are the class' own when it's called on one
class Object
  attr_accessor :note
  def label = @label
  def label=(x)
    @label = x
  end
  def memo = @memo ||= "memo of #{is_a?(Class)}"
  def labelled? = defined?(@label) ? true : false
end
class Foo
  @label = :foo
end
p Foo.label, Mod.label, Foo.labelled?, Mod.labelled?
Foo.label = 3
Foo.note = "kept"
p Foo.label, Foo.memo, Foo.memo, Foo.new.memo, Foo.note, Mod.note
o = Foo.new
o.label = 1
o.note = 2
p o.label, o.note, Foo.label, Foo.note

# Module's comes before Object's, private or not
class Object
  private def nearest = :object
end
class Module
  def nearest = :module
end
p Foo.nearest, Foo.public_send(:nearest), Mod.send(:nearest)
begin
  Foo.new.nearest
rescue NoMethodError => e
  puts e.class
end
