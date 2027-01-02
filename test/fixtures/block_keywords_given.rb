# A call's keywords go to a block's keywords, and a Hash to a parameter that would have nothing
def tag(name) = yield(class: name, id: 1)
p tag("x") { |content, **attrs| [content, attrs] }
def item = yield(1, label: "L")
p item { |x, opts, **o| [x, opts, o] }
p item { |x, *r, **o| [x, r, o] }
p item { |x, opts| [x, opts] }
p proc { |n, z: 0, **o| [n, z, o] }.call(z: 5, w: 1)
p proc { |n, z: 0| [n, z] }.call(z: 5)
p 5.instance_exec(a: 1) { |n, **o| [n, o] }
p [{ a: 1 }].map { |h, k: 1| [h, k] }
p ->(h, k: 1) { [h, k] }.call({ a: 1 })
p ->(h, **o) { [h, o] }.call({ a: 1 })
p ->(h, **o) { [h, o] }.call(1, a: 1)
p (->(a, b, **o) { [a, b, o] }.call(1) rescue "raised")
p [proc { |a, b = 1| }, proc { |a = 1| }, proc { |a, b = 1, c| }, proc { |a = 1, b| }, proc { |a = 1, *b| }, proc { |a, k: 1| }, proc { |k:| }].map(&:arity)
p [->(a, b = 1) {}, ->(a = 1) {}, ->(a, b = 1, c) {}, ->(a, k: 1) {}, ->(a, k:) {}, ->(**o) {}].map(&:arity)
