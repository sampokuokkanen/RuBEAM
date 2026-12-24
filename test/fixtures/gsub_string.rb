# sub and gsub with a String pattern: a block, a hash, backslashes in the replacement
p "a.b.c".gsub(".") { |m| "<#{m}>" }, "a.b.c".sub(".") { "-" }, "abc".gsub("x") { "y" }
p "a.b".gsub(".", "." => "!"), "a.b".sub(".", { "x" => 1 }), "a.b.c".gsub(".", "-"), "a.b.c".sub(".", "-")
p "a.b".gsub(".", "[\\0]"), "a.b".gsub(".", "\\\\"), "a.b".sub(".", "\\&\\&"), "ab".gsub("", "-"), "ab".gsub("") { "+" }
s = "x$L y$L"
s.gsub!("$L") { "1" }
p s, s.sub!("zz") { "1" }, "é.é".gsub("é") { |m| m.upcase }
n = 0
p "aXbXc".gsub("X") { n += 1; n.to_s }, n
