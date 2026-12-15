s = "Hello World, hello Ruby"
p s =~ /world/i, $~[0], $`, $', s.match(/(?<word>h\w+)\s(\w+)/i)[:word], $2
p s.gsub(/o/, "0"), s.sub(/(\w+) (\w+)/, '\2 \1'), s.gsub(/l+/) { |m| m.upcase }
p s.scan(/[A-Z]\w+/), s.scan(/(h)(e)/i), s.split(/,\s*/), "a1b22c".split(/\d+/)
p s.index(/W/), s[/R\w+/], s[/(\w+) (\w+)/, 2], s.match?(/xyz/), s !~ /xyz/
p "x-y_z".gsub(/[-_]/, "-" => "+", "_" => "*"), "aaa".gsub(/a/, '\0\0'), "line1\nline2" =~ /^line2$/
p /a.b/m.match?("a\nb"), /a.b/.match?("a\nb"), Regexp.escape("a.b*c"), Regexp.union("a.", /b+/).source
w = "running"
w2 = w.dup
w2.gsub!(/ing$/, "")
r = w2.sub!(/zzz/, "y")
p w, w2, r
case "2024-01-15"
when /^(\d+)-(\d+)/ then p [$1, $2]
end
def inner = "abc" =~ /(b)/
"xyz" =~ /(y)/
inner
p $1
rx = /#{"wor"}ld/i
p rx, rx.source, s =~ rx, /(?m:a.c)/.match?("a\nc")
p "aXbXc".gsub(/X/, "-"), "path/to".gsub(/\//, "::"), "a.b".sub(/\./, "!"), "xx\nmb".gsub(/mb$/, "M"), "abmb" =~ /mb$/, "mbab" =~ /^mb/, "ab".gsub(/^ab$/, "Z")
p "rosettacode".scan(/t/), "hello" =~ /l/, "hello".index(/l/, 3), "a\nwr".gsub(/^wr/, "R")
