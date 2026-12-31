# What a class defines itself, and what it has from a module or a superclass
module Named
  def name = "named"
  def label = "label"

  private

  def hidden = 1
end

class Base
  include Named
  attr_accessor :size
  def label = super.upcase
  def base = 1

  protected

  def kin = 5

  private

  def secret = 2
end

class Sub < Base
  def sub = 3
  define_method(:made) { 4 }
end

[Named, Base, Sub].each do |c|
  %i[name label hidden size base kin secret sub made none].each do |m|
    puts "#{c}##{m}: #{c.method_defined?(m)} #{c.method_defined?(m, false)} #{c.method_defined?(m, true)} #{c.private_method_defined?(m, false)} #{c.public_method_defined?(m.to_s, false)} #{c.protected_method_defined?(m)}"
  end
end
