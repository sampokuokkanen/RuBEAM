# `if defined?(X)` and `unless defined?(X)` outside methods
puts "a" unless defined?(String)
puts "b" if defined?(String)
puts "c" if defined?(::Enumerator)
puts "d" if defined?(Nope)
puts "e" unless defined?(Nope)
puts "f" if defined?(puts)
puts "g" unless defined?(@zz)
if defined?(Nope::Deep)
  puts "h"
else
  puts "i"
end
if defined?(Comparable)
  Shiny = 1
else
  Shiny = 2
end
class Mine; end
puts "j" if defined?(Mine)
puts "k" unless defined? Mine
module Fallback
  Enumerator = Enumerable::Enumerator unless defined?(::Enumerator)
  Own = 5 unless defined?(Own)
  puts "l" if defined?(::Hash)
  puts "m" unless defined?(::Hash)
end
class Later; def hi = "hi"; end unless defined?(Later)
module Diffy; end unless defined? Diffy
p Shiny, Fallback::Own, Fallback.const_defined?(:Own), Later.new.hi, Diffy
p respond_to?(:puts, true), respond_to?(:puts), Object.new.respond_to?(:raise, true), 5.respond_to?(:format, true), 5.respond_to?(:format)
p defined?(raise), defined?(nope_x), defined?(format), Later.new.respond_to?(:nope, true)
if !defined?(Fresh::VERSION)
  module Fresh
    module VERSION
      MAJOR = 2
      STRING = [MAJOR, 1].join(".")
    end
  end
end
puts "n" if !defined?(String)
puts "o" unless !defined?(String)
p Fresh::VERSION::STRING
