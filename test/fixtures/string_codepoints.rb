# Characters are codepoints, as in Ruby (not Elixir's graphemes); strip's
# whitespace is ASCII and NUL; slices past either end are nil
e = "éx"
f = "\u{1F44D}\u{1F3FD}!"
w = "　a b　"
p e.length, e.size, f.length, e.reverse, f.reverse, e.chars, f.chars, "".chars, "".reverse
p e[0], e[1], e[0, 2], e[-1], e.slice(1..), f[1], f[0, 1], e[1...-1], e[3..], e[4..], e[-4..], e[..-2], "abc"[2..-3], "abc"[1..0]
p e.ljust(5, "*"), e.rjust(5), e.center(6, "-"), "abc".center(10, "12"), "abc".ljust(8, "xyz"), "abc".rjust(8, "xyz"), "ab".center(9, "é·"), "abcdef".ljust(3)
begin; "a".ljust(3, ""); rescue => x; p x; end
p w.strip, w.lstrip, w.rstrip, " \t\n\v\f\r\0a\0 ".strip, "\0 a".lstrip, "a \0".rstrip, "   ".strip, "".strip, "x".strip, " é ".strip
p e.index("x"), f.index("!"), e.rindex("x"), e.each_char.to_a.size, "aaa".rindex("aa"), "abcabc".rindex("b", 3), "abc".rindex(""), "abc".rindex("", 1), "abc".rindex("c", -5), "héllo héllo".rindex("é"), "héllo".rindex("l", -2)
p "ÉCOLE straße".downcase, "école straße".upcase, "école".capitalize, "ﬀ".upcase, "Hé Ǆ".swapcase
p e.start_with?("e"), e.end_with?("x"), e.include?("́")
p e.ord, f.bytesize, e.scan(/./).size
p e.sub("x", "y"), e.tr("e", "E"), e.squeeze, e.succ, "aé".unpack("U*")
p "%-5s|" % e, "%5s|" % e, "%.2s|" % e, "%c" % "éa", "%05d" % -42, "%+6.1f" % 3.14159, "%-6d|" % 7
s = e.dup; s.insert(1, "Z"); p s
p e.chop, e.chomp("x"), f.chop, "ab\r\n".chop, "é".chop, "".chop, "a\r".chop
p e.count("e"), e.delete("e"), e.count("́"), "hello world".count("lo"), "hello".count("a-y", "^l"), "héllo".delete("é"), "aaébbéé".squeeze, "aabbcc".squeeze("a-b"), "hello".delete("l", "lo")
p "héllo"[1..2], "héllo".slice!(1, 2), "héllo".partition("l"), "héllo".rpartition("l"), "héllo".partition(/l+/), "héllo".rpartition(/l/)
s = "héllo"; s[1, 2] = "EY"; p s
s = "héllo"; s[1..] = "!"; p s
s = "héllo"; x = s.slice!(1..2); p x, s
p "héllo".index("l", 3), "héllo".index("l", -2), "é".ord, "".chr, "éa".chr, :"héllo".length, "ab".each_grapheme_cluster.to_a, e.each_grapheme_cluster.to_a.size
begin; "".ord; rescue => x; p x; end
p "  héllo  ".strip("") rescue p $!
p "xxhéxx".strip("x"), "xxhéxx".lstrip("x"), "xxhéxx".rstrip("x")

u = "héllo wörld ñ"
p u[0], u[1], u[12], u[13], u[-1], u[-13], u[-14], u[1, 3], u[12, 5], u[13, 1], u[14, 1], u[-3, 2], u[1..], u[2...-2], u[0, 0], u.slice(5, 100)
p u[13..], u[14..], u[5..], u[-3..], u[0...], u[2..100], u[2...13], "é"[1..], "é"[2..], ""[0..], ""[1..]
p u.length, "Ü".length, ("é" * 100 + "a" * 100).length, ("a" * 100 + "é").length, ("a" * 70 + "é")[65..], ("a" * 70 + "é")[70], ("a" * 70 + "é")[69, 2]

p [1,2,3][-4..], [1,2,3][-5..1], [1,2,3][-3..], [1,2,3][-4...2]
a = [1, 2, 3]
p a[3, 1], a[4, 1], a[-4, 2], a[0, -1], a[1, 9], a[3..], a[4..], a[1..0], a[-2..], a[..-2], a[...1], a[1, 0], a.slice(2..9), [][0..], [][1..], [][0, 1]
b = [1, 2, 3, 4]; p b.slice!(1..2), b
p "hello world".count("lo"), "hello".count("a-y", "^l"), "héllo".count("é"), "héllo".delete("é"), "hello".delete("l", "lo"), "hello".delete("x"), "".delete("a"), "aaa".delete("a"), "abc".delete("^b"), "héllo wörld".delete("a-z"), "a-b".delete("-"), "a\\b".delete("\\\\"), "abc".count(""), "hello".delete("lh")
p "éx".count("́"), "éx".delete("́"), "^a^".delete("^"), "ab^".count("^a")
