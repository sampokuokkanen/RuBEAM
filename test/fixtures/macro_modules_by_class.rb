# Modules that a class method mixes in go to the classes that have that method, and no others
module Auditing
  module Model; def save = "audited " + super; end
  module Macro; def audited; include Model; end; end
end
class Rec; def save = "saved"; end
class Del < Rec
  class << self
    %w[audited tagged].each { |n| define_method(n) { puts "del #{n}" } }
  end
  audited
end
p Del.new.save, Del.include?(Auditing::Model)
class Dyn < Rec
  def self.method_missing(n, *) = puts("any #{n}")
  def self.respond_to_missing?(*) = true
  audited
end
p Dyn.new.save, Dyn.include?(Auditing::Model)

# a module's `self.included` runs again for a subclass that calls the method again
module Tracked
  def self.included(base)
    base.instance_variable_set(:@events, []); base.extend(ClassMethods)
  end
  module ClassMethods; def events = @events; def on(e) = @events << e; end
end
module Macros
  def tracked(*names); include Tracked; names.each { |n| on(n) }; end
end
class Base; extend Macros; end
class Order < Base; tracked :paid; end
class BigOrder < Order; tracked :shipped; end
p Order.events, BigOrder.events
