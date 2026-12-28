# Integer() and String#to_i, #hex and #oct: prefixes, bases and underscores
def t2(*a, **k)
  p Integer(*a, **k)
rescue ArgumentError, TypeError => e
  puts "#{a.inspect} #{e.class}: #{e.message}"
end
["0x1f", "0X1F", "-0x1f", "0b101", "0B11", "0o17", "017", "0d19", " 42 ", "1_000", "1__0", "_1", "1_", "0x", "0b2", "08", "", " ", "+5", "- 5", "4.5", "0x_1", "0_8", "\n7\n", "0"].each { |s| t2(s) }
t2("ff", 16); t2("0xff", 16); t2("0b1", 16); t2("z", 36); t2("12", 2); t2("0b11", 2); t2("0o7", 8); t2("017", 8)
t2("x", exception: false); t2(nil, exception: false); t2(nil); t2([1]); t2(3.9); t2("1f", 16, exception: false)
p "0x1f".hex, "0x1f".to_i(16), "0b11".to_i(0), "0x1f".to_i(0), "0x1f".to_i, "017".oct, "0x1f".oct
strs = ["0x1f", "-0x1f", "+0x1F", "0b101", "0o17", "017", "0d19", " 42 a", "1_000", "1__0", "_1", "1_", "0x", "0b2", "08", "", "zz", "70d5", "0_8", "0x_1", "12abc", "-  5", "é5", "\n9"]
strs.each { |s| p [s, s.to_i, s.to_i(0), s.to_i(2), s.to_i(8), s.to_i(10), s.to_i(16), s.to_i(36), s.hex, s.oct] }
