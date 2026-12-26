# a file whose gem isn't there, named only by a method: nothing until it's called
module Images
  autoload :Fast, "unloadable/fast"
  autoload :Plain, "unloadable/plain"
  autoload :Old, "unloadable/old"
  def self.pick(kind) = kind == :fast ? Images::Fast : Images::Plain
  # by its short name, and one of the same name nearer by
  def self.short = Fast
  module Shelf
    class Fast; end
    def self.near = Fast
  end
end
p Images.pick(:plain).name
begin
  Images.pick(:fast)
rescue LoadError => e
  puts e.message
end
begin
  Images.short
rescue LoadError => e
  puts e.message
end
def old = Images::Old
begin
  old
rescue LoadError => e
  puts e.message
end
p Images::Shelf.near.name
