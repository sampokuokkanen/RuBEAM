# with_index after a method given no block: the method itself, its block given each element's number
xs = [3, 1, 2]
def t(n)
  puts "#{n}: #{yield.inspect}"
rescue StandardError, NotImplementedError => e
  puts "#{n}: #{e.class}"
end
t("sort_by") { xs.sort_by.with_index { |x, i| -i } }
t("sort_by1") { xs.sort_by.with_index(1) { |x, i| [x % 2, i] } }
t("sort_by e") { xs.sort_by.each_with_index { |x, i| -i } }
t("min_by") { xs.min_by.with_index { |x, i| -i } }
t("max_by") { xs.max_by.with_index { |x, i| -i } }
t("minmax_by") { xs.minmax_by.with_index { |x, i| -i } }
t("group_by") { xs.group_by.with_index { |x, i| i % 2 } }
t("partition") { xs.partition.with_index { |x, i| i > 0 } }
t("select") { xs.select.with_index { |x, i| i > 0 } }
t("filter") { xs.filter.with_index { |x, i| i > 0 } }
t("reject") { xs.reject.with_index { |x, i| i > 0 } }
t("filter_map") { xs.filter_map.with_index { |x, i| x if i > 0 } }
t("flat_map") { xs.flat_map.with_index { |x, i| [x] * i } }
t("collect_concat") { xs.collect_concat.with_index { |x, i| [x, i] } }
t("find") { xs.find.with_index { |x, i| i == 1 } }
t("detect") { xs.detect.with_index { |x, i| i == 1 } }
t("find_index") { xs.find_index.with_index { |x, i| i == 1 } }
t("index") { xs.index.with_index { |x, i| i == 1 } }
t("find_all") { xs.find_all.with_index { |x, i| i == 1 } }
t("take_while") { xs.take_while.with_index { |x, i| i < 2 } }
t("drop_while") { xs.drop_while.with_index { |x, i| i < 2 } }
t("uniq") { [1, 1, 2].each_with_index.uniq { |x, i| x } }
t("sum") { xs.each_with_index.sum { |x, i| x * i } }
t("each_slice m") { xs.each_slice(2).with_index.map { |x, i| [x, i] } }
t("chunk_while") { xs.chunk_while { |a, b| a < b }.with_index.map { |x, i| [x, i] } }
t("each_cons") { xs.each_cons(2).with_index.map { |x, i| [x, i] } }
t("each_char") { "abc".each_char.with_index.map { |x, i| x * i } }
t("times") { 3.times.with_index(2).map { |x, i| x * i } }
t("map") { xs.map.with_index(1) { |x, i| x * i } }
t("each") { xs.each.with_index(1) { |x, i| x * i } }
t("hash map") { { a: 1, b: 2 }.map.with_index { |(k, v), i| [k, v, i] } }
t("hash sel") { { a: 1, b: 2 }.select.with_index { |(k, v), i| i == 1 } }
t("hash rej") { { a: 1, b: 2 }.reject.with_index { |(k, v), i| i == 1 } }
t("hash sort_by") { { a: 1, b: 2 }.sort_by.with_index { |(k, v), i| -i } }
t("hash min_by") { { a: 1, b: 2 }.min_by.with_index { |(k, v), i| -i } }
t("range") { (1..3).select.with_index { |x, i| i != 1 } }
t("range sort_by") { (1..3).sort_by.with_index { |x, i| -i } }
t("each_with_object") { xs.each.with_object([]) { |x, acc| acc << x * 2 } }
t("map with_object") { xs.each_with_index.with_object([]) { |(x, i), acc| acc << x * i } }
t("find none") { xs.find.with_index { |x, i| i == 9 } }
t("sort_by!") { ys = xs.dup; ys.sort_by!.with_index { |x, i| -i }; ys }
t("map!") { ys = xs.dup; ys.map!.with_index { |x, i| x * i }; ys }
t("select!") { ys = xs.dup; ys.select!.with_index { |x, i| i > 0 }; ys }
t("reject!") { ys = xs.dup; ys.reject!.with_index { |x, i| i > 0 }; ys }
t("each_entry") { xs.each_entry.with_index.to_a }
t("sort_by size") { xs.sort_by.size }
t("sort_by next") { xs.sort_by.map { |x| x } }
t("sum by") { xs.sort_by.with_index.to_a }
t("to_h") { xs.each_with_index.to_h { |x, i| [x, i] } }
t("uniq2") { xs.each_with_index.max_by { |x, i| x } }
t("reverse_each") { xs.reverse_each.with_index { |x, i| x } }
t("transform") { { a: 1, b: 2 }.transform_values.with_index { |v, i| v * i } }
t("transform_k") { { a: 1, b: 2 }.transform_keys.with_index { |v, i| "#{v}#{i}" } }
t("any") { xs.each_with_index.any? { |x, i| x == i } }
class Rows
  attr_reader :r
  def initialize = @r = [3, 1, 2]
  def go = (@r.map!.with_index(1) { |x, i| x * i }; @r)
  def sort = (@r.sort_by!.with_index { |x, i| -i }; @r)
  def trim = (@r.reject!.each_with_index { |x, i| i == 1 }; @r)
end
p Rows.new.go, Rows.new.sort, Rows.new.trim
r = Rows.new
r.r.map!.with_index { |x, i| x + i }
p r.r
h = { a: 1, b: 2, c: 3 }
h.select!.with_index { |(k, v), i| i > 0 }
p h
h.delete_if.with_index { |(k, v), i| i > 0 }
p h
p [3, 1, 2].map!.with_index { |x, i| x * i }, [[1, 2], [3, 4]].sort_by.with_index { |(a, b), i| -b * i }
seen = []
p [5, 6, 7].find.with_index(1) { |x, i| seen << i; x == 6 }, seen
p [5, 6, 7].select.with_index { |x, i| break x if i == 1 }
p [[1, 2], [3, 4]].select.with_index { |x, i| x.is_a?(Array) && i == 1 }
p %w[a b].flat_map.with_index { |x, i| ["#{x}#{i}", [i]] }, [1, 2].sort_by.with_index(&->(x, i) { -i })
p [4, 5].group_by.with_index { |x, i| [4, 5].max_by.with_index { |y, j| -j } + i }
