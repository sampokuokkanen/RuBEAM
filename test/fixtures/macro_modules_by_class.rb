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
# classes that have the macro's name in ways of their own
module Aud
  module Model; def save = "audited " + super; end
  module Macro; def audited(*) = include(Model); end
end
class Kept; def save = "saved"; end
module AnyName
  def method_missing(n, *) = puts("any #{n}")
  def respond_to_missing?(*) = true
end
module Listing
  %w[audited tagged].each { |n| define_method(n) { |*| puts "listed #{n}" } }
end
class Given < Kept; extend Aud::Macro; end
class K1 < Given
  class << self
    alias_method :audited, :name
  end
  audited
end
class K2 < Kept
  extend AnyName
  audited
end
class K3 < Kept
  def self.make(n) = define_singleton_method(n) { |*| puts "made #{n}" }
  make "audited"
  audited
end
class K4 < Kept
  extend Listing
  audited
end
class K5 < Given; audited; end
[K1, K2, K3, K4, K5].each { |c| puts "#{c} #{c.new.save} #{c.include?(Aud::Model)}" }
class Noted < Kept
  extend Aud::Macro
  TABLE = "audited"
  def self.note(*) = nil
  note :audited
  audited
end
p Noted.new.save
