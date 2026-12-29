# methods that extended modules get once the program runs: the last module's comes first
module A; def m = :a; def a = 1; end
module B; def m = :b; end
module Deep; def deep = :deep; end
module C; include Deep; def m = :c; end
class One; extend A, B; end
class Two; extend A; extend B; extend A; end
class Three; extend A; extend C; end
module Mod; extend A, B; end
module Mod2; extend A; extend B; end
p One.m, Two.m, Three.m, Mod.m, Mod2.m, Three.deep
module E1; end
module E2; end
class Four; extend E1, E2; end
class Five; extend E1; extend E2; end
module Mod3; extend E1; extend E2; end
E1.class_eval("def z = 1")
E2.class_eval("def z = 2")
p Four.z, Five.z, Mod3.z

# they change the class's own variables
module Ext; end
class Host
  extend Ext
  class << self; attr_accessor :items, :h, :n; end
end
Host.items = []
Host.h = {a: [1]}
Host.n = 1
Ext.class_eval("def add(x)\n @items << x\n @h[:a] << x\n @h[:b] ||= 2\n @n += 1\n @items.map! { |i| i * 2 }\n [1].each { |z| @items.push(z) }\n self\nend")
Host.add(1)
Host.add(2)
p Host.items, Host.h, Host.n

# and an eval'd method gives back the argument it changed
class Box; end
Box.class_eval("def fill(xs, y) = xs << y\ndef run; xs = []; fill(xs, 1); fill(xs, 2); xs; end\ndef two(a, b)\n b << 1\n a\nend\ndef run2; q = [0]; two(5, q); self.two(6, q); q; end")
p Box.new.run, Box.new.run2
