# What a block given to an enumerator leaves as the value: what was iterated over
a = [3, 1, 2]
h = {a: 1, b: 2}
def t(name)
  r = begin
    yield.inspect
  rescue StandardError => e
    "#{e.class}: #{e.message[0, 60]}"
  end
  puts "#{name}: #{r}"
end
t("each") { a.each.with_index { |x, i| x } }
t("each_with_index") { a.each_with_index.with_index { |x, i| x } }
t("each_index") { a.each_index.with_index { |x, i| x } }
t("reverse_each") { a.reverse_each.with_index { |x, i| x } }
t("map") { a.map.with_index { |x, i| [x, i] } }
t("flat_map") { a.flat_map.with_index { |x, i| [x, i] } }
t("select") { a.select.with_index { |x, i| i > 0 } }
t("each_slice") { a.each_slice(2).with_index { |x, i| x } }
t("each_cons") { a.each_cons(2).with_index { |x, i| x } }
t("each_slice off") { a.each_slice(2).with_index(5) { |x, i| x } }
t("each_slice ewi") { a.each_slice(2).each_with_index { |x, i| x } }
t("each_slice map") { a.each_slice(2).map { |x| x.sum } }
t("each_slice map wi") { a.each_slice(2).map.with_index { |x, i| [x, i] } }
t("each_slice wi map") { a.each_slice(2).with_index.map { |x, i| [x, i] } }
t("each_slice to_a") { a.each_slice(2).to_a }
t("each_slice size") { a.each_slice(2).size }
t("each_slice each") { a.each_slice(2).each { |x| x } }
t("times") { 3.times.with_index { |x, i| x } }
t("times ewi") { 3.times.each_with_index { |x, i| x } }
t("times map") { 3.times.map { |x| x * 2 } }
t("times map wi") { 3.times.map.with_index { |x, i| x * i } }
t("times each") { 3.times.each { |x| x } }
t("times to_a") { 3.times.to_a }
t("upto") { 1.upto(3).with_index { |x, i| x } }
t("downto") { 3.downto(1).with_index { |x, i| x } }
t("step") { 1.step(5, 2).with_index { |x, i| x } }
t("range each") { (1..3).each.with_index { |x, i| x } }
t("range each_slice") { (1..3).each_slice(2).with_index { |x, i| x } }
t("range step") { (1..5).step(2).with_index { |x, i| x } }
t("range ewi") { (1..3).each_with_index.with_index { |x, i| x } }
t("hash each") { h.each.with_index { |(k, v), i| k } }
t("hash each_pair") { h.each_pair.with_index { |(k, v), i| k } }
t("hash each_key") { h.each_key.with_index { |k, i| k } }
t("hash each_value") { h.each_value.with_index { |k, i| k } }
t("hash each_slice") { h.each_slice(1).with_index { |x, i| x } }
t("hash map") { h.map.with_index { |(k, v), i| [k, v, i] } }
t("hash select") { h.select.with_index { |(k, v), i| i == 0 } }
t("each_char") { "abc".each_char.with_index { |c, i| c } }
t("each_line") { "a\nb".each_line.with_index { |c, i| c } }
t("each_byte") { "ab".each_byte.with_index { |c, i| c } }
t("each_entry") { a.each_entry.with_index { |c, i| c } }
t("chars") { "abc".chars.each_with_index { |c, i| c } }
t("each_char ewi") { "abc".each_char.each_with_index { |c, i| c } }
t("cycle") { a.each_with_object([]).with_index { |(x, acc), i| acc << x + i } }
t("each_char each") { "abc".each_char.each { |c| c } }
t("each_key each") { h.each_key.each { |c| c } }
t("group_by") { a.group_by.with_index { |x, i| i % 2 } }
t("reject") { a.reject.with_index { |x, i| i == 0 } }
t("each_index each") { a.each_index.each { |i| i } }
t("nested") { a.each_slice(2).with_index.with_index { |x, i| x } }

# what it goes over is worked out once
class Counter
  attr_reader :asked, :list
  def initialize = (@asked = 0; @list = [1, 2, 3])
  def items
    @asked += 1
    @list
  end
  def pairs(&blk) = @list.each_slice(2).with_index(&blk)
  def own
    @list.each_slice(2).with_index { |x, i| @list << 9 if i == 0 }
  end
end
c = Counter.new
r = c.items.each_slice(2).with_index { |x, i| x }
p r, c.asked
p c.pairs { |x, i| x }
c.own
p c.list

# variables outside the block
sum = 0
seen = []
r = a.each_slice(2).with_index { |x, i| sum += x.sum * i; seen << i }
p sum, seen, r
a.each_cons(2).with_index(1) { |x, i| sum += i }
p sum
def last_line(xs)
  out = []
  xs.each_slice(2).with_index { |x, i| out << [i, x] }
end
p last_line([1, 2, 3])
def slices(xs) = xs.each_slice(2) { |x| x }
p slices([1, 2, 3])

# break's own value
p a.each_slice(2).with_index { |x, i| break i if i == 1 }
p 5.times.each { |i| break i * 10 if i == 3 }

# readers named as an Integer's methods
class Schedule
  def times = [5, 6]
  def step = [7]
end
s = Schedule.new
p s.times.each { |t| t }, s.times.each_with_index { |t, i| t }, s.step.each { |t| t }
n = 4
p n.times.with_index { |x, i| x }, n.times.each { |x| x }
none = nil
p none&.each_slice(2)&.with_index { |x, i| x }

# nested, and as arguments
p [[1, 2], [3]].map { |xs| xs.each_slice(1).with_index { |x, i| x } }
p({b: 1}.each.with_index(3).map { |(k, v), i| [k, v, i] })
p (1..4).each.with_index.select { |x, i| i.odd? }
p h.each.with_index.to_a, (1..3).each.to_a, h.each.to_h { |k, v| [v, k] }, (1..3).each.map { |x| x * 2 }

# a block passed on, which may not be there
def in_slices(xs, n, &blk) = xs.each_slice(n, &blk)
def numbered(xs, &blk) = xs.each_slice(2).with_index(&blk)
def unnamed(xs, &) = xs.each_slice(2, &)
p unnamed(a).to_a
p in_slices(a, 2).to_a, in_slices(a, 2) { |x| x }, numbered(a).to_a, numbered(a) { |x, i| x }
p a.each_slice(2).each(&:first), [[1, 2]].each_slice(1).each(&:first)
require "set"
set = Set[1, 2, 3]
p set.each_slice(2) { |x| x }.class, set.each_with_index { |x, i| x }.class, set.each_slice(2).to_a, set.each_slice(2).with_index { |x, i| x }.class
