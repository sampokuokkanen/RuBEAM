# classes in a file's `begin … rescue LoadError`, and a superclass held in a local
begin
  require_relative "guarded_classes/there"
  class Uses < There
    def x = "uses #{super}"
  end
rescue Gem::LoadError
  class Uses; def x = "none"; end
end
begin
  require_relative "guarded_classes/there"
  require "surely/not/there"
  class Not; end
rescue LoadError
  class Instead; def x = "instead"; end
end
p Uses.new.x, Instead.new.x, defined?(Not)
module Guarded
  begin
    gem "json"
    require_relative "guarded_classes/there"
    class Inner < ::There
      def x = "inner #{super}"
    end
  rescue Gem::LoadError
  end
end
p Guarded::Inner.new.x
module M
  class Abs
    def x = "abs"
  end
  parent = const_defined?(:Abs) ? Abs : Object
  class A < parent
    def x = super + "!"
  end
  other = const_defined?(:Nope) ? Nope : Abs
  class B < other; end
  third = Abs
  class C < third; end
  fourth = const_defined?(:String) ? Array : Hash
  class D < fourth; end
end
p M::A.new.x, M::B.superclass, M::C.superclass, M::D.superclass
module Rm
  remove_const(:Only) if const_defined?(:Only)
  class Only; def x = "only"; end
end
p Rm::Only.new.x, Ractor.current == Ractor.main, Pathname.new("/a/b").basename.to_s
# what ran before a require that fails did run, and `require` raises no Gem::LoadError
begin
  READY = [true]
  require "surely/not/there"
  class Never; end
rescue LoadError
  p READY
end
begin
  gem "surely-not-there"
  require "surely/not/there"
  class Never; end
rescue Gem::LoadError
  puts "no gem"
end
module Own
  parent = const_defined?(:String, false) ? Array : Hash
  class A < parent; end
  other = const_defined?(:String, true) ? Array : Hash
  class B < other; end
end
p Own::A.superclass, Own::B.superclass
