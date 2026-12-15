require "set"
s = Set.new([3, 1, 2, 3])
p s.size, s.include?(2), s.member?(9), s.to_a.sort, s.empty?, Set.new.empty?
s.add(5)
s << 1
p s.size, s.add?(5), (s.add?(6) ? true : false), s.size
t = Set[1, 2, 10]
p (s | t).size, (s & t).to_a.sort, (s - t).to_a.sort, (s ^ t).to_a.sort, (s + t).size
p t.subset?(Set[1, 2, 10, 11]), t.superset?(Set[1]), t.disjoint?(Set[99]), t.intersect?(Set[2])
p Set[1, 2] == Set[2, 1], Set === t, t.is_a?(Enumerable), t.map { |x| x * 2 }.sort, t.select(&:even?).class
t.delete(10)
p t.to_a, t.inspect, t.to_s, Set[[1, 2]].include?([1, 2]), t.min, t.sort, t.sum, t.count, t.first
u = t.dup
u << 99
p t.size, u.size, t.frozen?, Set.new(%w[a B]).map(&:downcase).to_set.include?("b"), [1, 1, 2].to_set.size
h = { Set[1] => :x }
p h[Set[1]], t.group_by(&:odd?).keys, t.each_slice(1).to_a, t.length, t.find { |x| x > 1 }
