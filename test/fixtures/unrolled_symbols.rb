class Hooks
  class << self
    [:before, :after].each do |kind|
      define_method "#{kind}_it" do |*names|
        [kind, kind.class, names]
      end

      alias_method :"append_#{kind}_it", :"#{kind}_it"
    end
  end

  %w(up down).each do |dir|
    define_method(:"go_#{dir}") { [dir, dir.class] }
  end
end
p Hooks.before_it(1), Hooks.append_after_it(2), Hooks.new.go_up

module Jar
  def commit = :own
  prepend Module.new { def commit = :prepended }
  def size = 1
end
class Request
  include Jar
end
p Request.new.commit, Request.new.size
p RUBY_VERSION < "3.4.", RUBY_VERSION >= "3.4"

module Tags
  settings = [:loading, :decoding]
  singleton_class.attr_accessor(*settings)
  delegate(*settings, to: Tags) if respond_to?(:delegate)
  NAMES = settings
end
Tags.loading = "lazy"
p Tags.loading, Tags.decoding, Tags::NAMES

class Options
  [:size, :color].each do |meth|
    meth_name = "default_#{meth}"
    define_method(meth_name) { meth_name }
    define_method("#{meth_name}=") { |v| [meth, v] }
  end
end
p Options.new.default_size, Options.new.send(:default_color=, 3)

class Renderer
  module Naming
    def label = "named"
  end
end
class Partial < Renderer; end
class Collection < Partial
  include Naming
end
p Collection.new.label
