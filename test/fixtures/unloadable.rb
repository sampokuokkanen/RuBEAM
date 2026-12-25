# a file whose gem isn't there, named only by a method: nothing until it's called
module Images
  autoload :Fast, "unloadable/fast"
  autoload :Plain, "unloadable/plain"
  def self.pick(kind) = kind == :fast ? Images::Fast : Images::Plain
end
p Images.pick(:plain).name
begin
  Images.pick(:fast)
rescue LoadError => e
  puts e.message
end
