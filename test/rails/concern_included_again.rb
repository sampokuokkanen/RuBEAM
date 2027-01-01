# A concern that a superclass includes already: its block doesn't run again (a plain module's hook does)
require "active_support"
require "active_support/concern"
require "active_support/callbacks"
module Counted
  extend ActiveSupport::Concern
  included do
    puts "included in #{self}"
    class_attribute :list, default: []
  end
  class_methods do
    def add(x) = self.list += [x]
  end
end
module Plain
  def self.included(base) = puts("plain in #{base}")
end
class Base
  include Counted
  include Plain
  add 1
end
class Sub < Base
  include Counted
  include Plain
  add 2
end
p Base.list, Sub.list
class Job
  include ActiveSupport::Callbacks
  define_callbacks :enqueue
end
class Delivery < Job
  include ActiveSupport::Callbacks
  define_callbacks :deliver
end
class Test < Delivery
end
Job.set_callback(:enqueue, :before) { puts "before" }
p Test.__callbacks.keys, Delivery.__callbacks.keys
Test.new.run_callbacks(:enqueue) { puts "run" }
