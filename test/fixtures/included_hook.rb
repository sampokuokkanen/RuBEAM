# What `def self.included(base)` does besides calls on base: all of it runs, with the module as self
module Registry
  LIST = []
  def self.included(base)
    puts "included in #{base}"
    base.extend(ClassMethods)
    base.setup :a
    remember(base)
    puts "names: #{names.inspect}"
  end
  def self.remember(base)
    @names ||= []
    @names << base.name
  end
  def self.names = @names
  module ClassMethods
    def setup(x) = (@setup = x)
    def setup_value = @setup
  end
end
class A; include Registry; end
class B
  include Registry
  p setup_value
end
p Registry.names, A.setup_value

module Checked
  def self.included(base)
    raise ArgumentError, "#{base} must have a size" unless base.method_defined?(:size)
    kind = base.name.downcase
    base.instance_variable_set(:@kind, kind)
  end
end
class C
  def size = 1
  include Checked
  def self.kind = @kind
end
p C.kind
module Early
  def self.included(base)
    return if base.respond_to?(:skip_me)
    puts "early #{base}"
  end
end
class E; def self.skip_me = 1; include Early; end
class F; include Early; end

module Ext
  def self.extended(base)
    puts "extended #{base}"
    %w[one two].each { |n| base.instance_variable_set("@#{n}", n) }
  end
  def values = [@one, @two]
end
class G; extend Ext; end
p G.values

module Feat
  def self.append_features(base)
    super
    puts "features #{base}"
    base.extend(M)
  end
  module M; def m = 1; end
end
class H; include Feat; end
p H.m
module Mid
  include Early
end
class I; include Mid; end
