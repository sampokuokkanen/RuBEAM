# `private def x` in a module that is opened again: a concern's ClassMethods, a plain module, a class
require "active_support"
require "active_support/concern"
module Scoping
  extend ActiveSupport::Concern
  module Default
    extend ActiveSupport::Concern
    module ClassMethods
      private
        def build(at = 1) = [:old, at]
    end
  end
end
module Scoping
  module Default
    module ClassMethods
      alias_method :__build, :build
      private def build(at = 2) = [:new, __build(at)]
    end
  end
end
class Top
  include Scoping
  include Scoping::Default
  def self.run = build
end
class Sub < Top; end
p Top.run, Sub.run
module Kept
  def self.included(base) = base.extend(ClassMethods)
  module ClassMethods
    def has? = false
    def open = :open_old

    private
      def build(at = place(), all: nil) = all ? nil : [:old, at]
      def place = 1
  end
end
module Kept
  module ClassMethods
    def has? = true
    alias_method :__build, :build
    private def build(at = place(), all: nil)
      [:new, __build(at, all: all)] if has?
    end
    private def open = :open_new
    protected def shared = :shared
    private
    public def seen = :seen
    def hid = :hid
  end
end
class Thing
  include Kept
  def self.run = [build, build(3), build(all: true), open, hid, shared]
end
p Thing.run, Thing.seen
%i[build open hid shared].each do |m|
  Thing.public_send(m)
rescue NoMethodError => e
  puts e.message
end

class Box
  def a = :a1
  private def b = :b1
  private_class_method def self.c = :c1
  def go = [a, b, self.class.send(:c)]
end
class Box
  private def a = :a2
  public def b = :b2
  def self.c = :c2
end
p Box.new.go, Box.new.b, Box.c, Box.private_instance_methods(false), Box.public_instance_methods(false).sort
