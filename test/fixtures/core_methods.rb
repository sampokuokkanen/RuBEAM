def t
  p yield
rescue => e
  puts "#{e.class}: #{e.message}"
end
class MA < Array; end
class MH < Hash; end

# String
t { s = +"a"; s << 65 << "b" << 0x3042; s }
t { s = +"a"; s.concat("b", "c", 100); s }
t { "hello".tr_s("l", "r") }
t { "aabbccdd".tr_s("a-c", "x") }
t { "aabbccdd".tr_s("^a-c", "*") }
t { "hello  world".tr_s("a-y", "b-z") }
t { "aBcÄ".swapcase(:ascii) }
t { s = +"aab"; s.tr_s!("a", "b"); s }
t { String.try_convert(3) }

# Integer
t { [2.pow(10), 2.pow(100, 7), 3.pow(5, -7), (-3).pow(3, 5)] }
t { 2.pow(-1, 5) }
t { 2.pow(3, 0) }
t { 2.pow(3, 1.5) }
t { [13.remainder(-4), -13.remainder(4), 7.remainder(2.5)] }
t { [12.gcdlcm(18), 3.coerce(4), 3.coerce(4.5)] }
t { [1234.digits, 1234.digits(100), 0.digits] }
t { 10.digits(1) }
t { 10.digits(-2) }
t { -3.digits }

# Array
t { a = [1, 2, 3, 4]; a.fill(0, 1, 2); a }
t { a = [1, 2, 3, 4]; a.fill(0); a }
t { a = [1, 2]; a.fill("x", 3, 2); a }
t { a = [1, 2, 3, 4]; a.fill(1..-2) { |i| i * i }; a }
t { a = [1, 2, 3, 4]; a.fill(-2) { |i| i * i }; a }
t { [1, 2].fill(0, -5..1) }
t { [1, 2].fill }
t { [1, 2, 3].combination(2).to_a }
t { [1, 2].repeated_combination(2).to_a }
t { [1, 2].repeated_permutation(2).to_a }
t { r = []; [1, 2, 3].combination(0) { |x| r << x }; r }
t { [1, 2, 3].combination(4).to_a }
t { n = 0; (1..40).to_a.combination(20) { n += 1; break if n == 5 }; n }
t { %w[aa b ccc].max { |a, b| a.size <=> b.size } }
t { %w[aa b ccc].min(2) { |a, b| a.size <=> b.size } }
t { r = []; [5, 6].each_index { |i| r << i }; r }
t { [1, 2].find(-> { :none }) { |x| x > 5 } }
t { [1, 2, 3].rfind { |x| x < 3 } }
t { [1, 2].cycle(2).to_a }
t { [1, 2].cycle("a") { } }
t { [[1, 2, 3].sample(2).size, [].sample(2), [1].sample(5)] }
t { [1].sample(-1) }
t { Array.try_convert([1]) }
t { MA[1, 2].class }
t { MA[1, 2].size }
t { MA.new([1, 2]).first }
t { Array.new([1, 2]) }

# Hash
A = { a: 1 }
B = { a: 1, b: 2 }
t { [A <= B, A < B, B >= A, B > A, A < A, A <= A, B <= A, { a: 2 } <= B] }
t { A < 3 }
t { [B.assoc(:b), B.rassoc(2), B.assoc(:c)] }
t { B.transform_keys({ a: :x }) }
t { B.transform_keys({ a: :x }) { |k| k.to_s } }
t { MH[a: 1].class }
t { MH[[[1, 2]]][1] }
t { h = { a: 1 }; h.replace(Hash.new(5)); h[:zz] }
