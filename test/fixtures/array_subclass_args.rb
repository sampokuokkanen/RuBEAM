# An instance of a class that extends Array is an array to Array's own methods
class Addrs < Array; end
a = Addrs.new([1, [2, Addrs.new([3])]])
p [a].flatten, [a].flatten(1), [0, a, [a]].flatten.size, a.flatten
b = [a, 5]
b.flatten!
p b
p [0] + a, [1, 9] - a, [1, 9] & a, [1, 9] | a
p [0].concat(a), [8, 9].zip(Addrs.new([1, 2])), [1].product(Addrs.new([7]))
p Array(a).size, [*a].size, [[1, 2], Addrs.new([3, 4])].to_h, [Addrs.new([1, 2])].transpose
p [Addrs.new([1, 2]), [3]].sum([]), [Addrs.new([1, 2])].flat_map { |x| x }
p [[1, 2]] == [Addrs.new([1, 2])], Addrs.new([1]) == [1], [1] == Addrs.new([1])
p [Addrs.new([2]), [1]].min, ([1, 2] <=> Addrs.new([1, 3]))
x, y = Addrs.new([1, 2])
p x, y
[Addrs.new([1, 2])].each { |m, n| p [m, n] }
p [Addrs.new([1, 2]), "z"].join("-")
