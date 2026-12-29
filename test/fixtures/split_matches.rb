# String#split by a regexp: empty matches, limits, both ends
p "a,b,,c,,".split(/,/), "a,b,,c,,".split(/,/, -1), "a,b,c".split(/,/, 2), "abc".split(//), "abc".split(//, 2), "abc".split(//, -1)
p " a  b ".split(/\s+/), " a  b ".split(/\s*/), "".split(/,/), "".split(/,/, -1), ",".split(/,/), "abc".split(/x/), "aXbxc".split(/x/i)
p "a1b22c".split(/\d+/), "a1b22c".split(/(\d+)/), "日本、語".split(/、/), "日本".split(//), "a\nb\r\nc".split(/\r?\n/), "aab".split(/a*/), "xay".split(/(?=a)/)
p "\xffa,b".b.split(/,/).size, "2026-12-29".split(/-/).map(&:to_i), "one  two".split(/ /), "abab".split(/(?<=b)/)
p "abc".split(/(x?)/), "a,b".split(/(,)/, 2), ",a".split(/(,)/), "aXbX".split(/(X)/, -1), "abc".split(/b/, -1), "abc".split(/c/, -1), "abc".split(/a/)
