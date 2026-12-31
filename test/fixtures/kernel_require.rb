# Kernel's methods called on Kernel, `require` among them
Kernel.require "json"
Kernel.require "set"
puts JSON.generate([1]), Kernel.format("%03d", 5), Kernel.rand(1), Kernel.Integer("5")
Kernel.puts "x"
Kernel.catch(:a) { Kernel.throw :a }
p Kernel.lambda { 1 }.call
begin
  Kernel.require "nothing_here"
rescue LoadError => e
  p e.path
end
begin
  Kernel.raise ArgumentError, "bad"
rescue ArgumentError => e
  p e.message
end
