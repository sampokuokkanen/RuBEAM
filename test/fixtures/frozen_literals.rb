# frozen_string_literal: true
# changing what the source shows is frozen (RuBEAM.Frozen), and what only
# looks like it
def t
  p yield
rescue FrozenError, NoMethodError => e
  puts "#{e.class}: #{e.message}"
end
t { a = [1].freeze; a << 2; a }
t { a = [1]; a << 2; a.freeze; a << 3; a }
t { a = { a: 1 }.freeze; a[:b] = 2; a }
t { a = { a: 1 }.freeze; a[:a] += 2; a }
t { a = { a: 1 }.freeze; a.delete(:a) }
t { s = "a"; s << "b"; s }
t { s = "a"; s.upcase!; s }
t { s = "a"; [1].each { s << "b" }; s }
t { s = "a#{1}"; s << "b"; s }
t { s = "a#{1}"; s.freeze; s.concat("b"); s }
t { s = nil; s = "a" if s; s << "b" }
# not frozen
t { s = +"a"; s << "b"; s }
t { s = "a".dup; s << "b"; s }
t { s = String.new; s << "b"; s }
t { s = "a"; s += "b"; s << "c"; s }
t { a = [1].freeze; a = [2]; a << 3; a }
t { a = [1].freeze.dup; a << 3; a }
t { a = [1].freeze; b = a.dup; b << 3; b }
t { s = "abc"; s.delete("b") }
t { a = [3, 1].freeze; [a.sort, a.map { |x| x + 1 }, a + [2]] }
t { h = { a: 1 }.freeze; h[:a] ||= 2; h }
def m(s) = s << "x"
t { m(+"q") }
t { s = "a"; r = [1, 2].map { |s| s + 1 }; [s, r] }
t { a = [1]; if a.empty? then a.freeze end; a << 2; a }
t { "abc".freeze.upcase! }
t { "abc".upcase! }
t { [2, 1].freeze.sort! }
t { [2, 1].freeze.sort }
t { "abc".dup.upcase! }
t { "abc".freeze.scrub! }
t { s = "a"; -> { s.clear }.call }
t { s = +"aa"; s.reverse! }
t { s = +"aa"; s.scrub! }
t { s = +"AA"; s.upcase! }
t { [1].freeze.delete(5) }
t { Ractor.make_shareable("x").upcase! }
t { a = Ractor.make_shareable([1]); a << 2 }
t { a = Ractor.make_shareable([1]); a + [2] }
