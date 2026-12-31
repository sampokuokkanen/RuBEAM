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

# One that's changed below where it's defined, and one defined as the program runs
class Lower < Base
  private :base
  public :secret
end
Lower.class_eval "protected def within = 1"
%i[base secret within kin].each do |m|
  puts "Lower##{m}: #{Lower.method_defined?(m)} #{Lower.method_defined?(m, false)} #{Lower.private_method_defined?(m)} #{Lower.protected_method_defined?(m)} #{Lower.protected_method_defined?(m, false)}"
end
p Named.private_method_defined?(:hidden, false), Lower.method_defined?(:base, true, true)
# the core's
p String.method_defined?(:upcase, false), Array.public_method_defined?(:map, false), Integer.method_defined?(:+, false), String.method_defined?(:none, false)
module Plain; end
p Plain.private_method_defined?(:initialize), Object.private_method_defined?(:initialize)
module Has
  private
  def initialize(*) = super()
end
module Inc; include Has; end
module No; end
p Inc.private_method_defined?(:initialize), Has.private_method_defined?(:initialize), No.private_method_defined?(:initialize)
