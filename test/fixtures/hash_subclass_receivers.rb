# What gives its receiver, on a Hash subclass's instance of each size, with a default and without
class Names < Hash
end
[3, 24, 25, 40].each do |n|
  [Names.new, Names.new(0), Names.new { |_, k| "no #{k}" }].each do |h|
    n.times { |i| h["k#{i}"] = i }
    p h.each { }.class, h.each_pair { }.class, h.each_with_index { }.class, h.each_slice(2) { }.class, h.each_cons(2) { }.class, h.each_entry { }.class
    p h.reverse_each { }.class, h.each_key { }.class, h.each_value { }.class, h.each_with_object([]) { |_, a| a }.class
    p h.itself.class, h.freeze.class, h.dup.class, h.to_h.class, h.to_hash.class, h.compact.class, h.merge({ "a" => 1 }).class, h.select { true }.class
    p h.each_with_index { }["zz"], h.reverse_each { }["zz"], h.compact["zz"], h.merge({ "a" => 1 }).size
    a = []
    h.reverse_each { |k, v| a << k if v < 2 }
    h.each_key { |k| a << k if k == "k1" }
    h.each_value { |v| a << v if v == 2 }
    p a
  end
end
