# match with a block: the block's value for a match, nil without one
n = 0
p "v1.2".match(/(\d)\.(\d)/) { |m| m[1].to_i + m[2].to_i }, /(\d)/.match("a7") { |m| n += 1; [m[1], $1, $~ == m] }, n
p "none".match(/\d/) { raise "not called" }, /\d/.match("none") { raise "not called" }, /\d/.match(nil) { 1 }
p "a1b2".match(/\d/, 2) { |m| m[0] }, /\d/.match("a1b2", 2) { _1[0] }, "ab".match("b") { |m| m.begin(0) }, :ab.match(/b/) { it.pre_match }
def first_number(s) = s.match(/\d+/) { |m| return m[0] } || "none"
p first_number("a12"), first_number("a")
total = 0
"5".match(/\d/) { |m| total += m[0].to_i }
p total, "5".match(/\d/), "x".then { |s| s.match(/x/) { s + "y" } }
p "5".match(/\d/, &:to_s), ("5".match(/6/) { 1 }).inspect
