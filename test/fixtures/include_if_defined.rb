# `include X if defined?(X)`: the module's `included` hook runs, as for any include
module Counted
  def self.included(base)
    base.extend(ClassMethods)
    base.class_eval { attr_accessor :count }
  end

  def up = self.count = count.to_i + 1

  module ClassMethods
    def counted? = true
  end
end

module Shop
  module Named
    def self.included(base) = base.class_eval { attr_writer :name }
    def name = "named #{@name}"
  end

  class Item
    include Named if defined?(Named)
    include Counted if defined?(::Counted)
  end

  class Plain
    if defined?(Missing)
      include Missing
    end
    include Missing if defined?(Shop::Missing)
    extend Counted::ClassMethods if defined?(Counted::ClassMethods)
  end
end

item = Shop::Item.new
item.up
item.name = "x"
p item.up, item.name, Shop::Item.counted?
p Shop::Plain.counted?, Shop::Plain.include?(Counted)

# a method of `class << self` is there for defined?
module Site
  class << self
    def root = "/"
  end
end
class Page
  if defined?(Site.root)
    def at = Site.root
  else
    def at = "nowhere"
  end
end
p Page.new.at
