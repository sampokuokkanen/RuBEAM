# core methods given arguments they don't take: Ruby's errors, and the
# conversions it makes first
def t
  p yield
rescue => e
  puts "#{e.class}: #{e.message}"
end
class S; def to_str = "bc"; end
class I; def to_int = 2; end
class A; def to_ary = [9, 8]; end
class Bad; def to_int = "x"; end
t { "abc".center }
t { "abc".center(1, 2, 3) }
t { "abc".center("x") }
t { "abc".center(nil) }
t { "abc".center(I.new) + "|" }
t { "abc".index(S.new) }
t { "abc".index(3) }
t { "abcd"[1.0, 2] }
t { [1, 2, 3].first(1.9) }
t { [1, 2, 3].first(Bad.new) }
t { [1].+(nil) }
t { [1] + A.new }
t { a = [1]; a.concat(A.new); a }
t { s = +"a"; s << S.new; s }
t { 3 + nil }
t { 3 + "a" }
t { 3 < "a" }
t { 3 < nil }
t { "a" + 1 }
t { "abc".tr("a") }
t { "abc".nothing }
t { { a: 1 }.merge(3) }
t { 3.gcd("a") }
t { 0 ** Rational(-1) }
# an error in a block is the block's
t { [1, 2].each_slice(2) { |x| x.first / 0 } }
t { [1, 2].each_slice(2) { |x| x.first("a") } }
