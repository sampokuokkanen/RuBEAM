# LoadError#path, and respond_to? for the readers that only some exceptions have
class Mine < LoadError; end
class Other; def path = "own"; end
class Where < LoadError
  attr_reader :path
  def initialize(path) = (super("no #{path}"); @path = path)
end
begin
  require "stat_missing"
rescue LoadError => e
  p e.path, e.respond_to?(:path), StandardError.new.respond_to?(:path)
end
p Mine.new("x").path, Other.new.path, Where.new("here").path, KeyError.new("a").respond_to?(:key), NameError.new("a").respond_to?(:name)
begin
  StandardError.new("cannot load such file -- q").path
rescue NoMethodError => e
  p e.message
end
