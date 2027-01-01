# a name given to several groups: the last of them that matched
R = /\A(?:\[(?<address>[0-9a-f:]+)\]|(?<address>[a-z.]+))(?::(?<port>\d+))?\z/
["[::1]:80", "a.b", "a.b:7", "!"].each do |s|
  m = R.match(s)
  p m && [m[:address], m["port"], m.names, m.named_captures, m.captures, m.to_a, m.begin(:address), m.offset("address"), m.values_at(:address, :port), m.deconstruct_keys([:address])]
  if R =~ s
    p $~[:address]
  end
end
p R.names, R.named_captures
if /(?<w>a)|(?<w>b)/ =~ "xb"
  p w
end
p "ab-ba".gsub(/(?<x>a)|(?<x>b)/) { "<#{$~[:x]}>" }, "ab".scan(/(?<x>a)|(?<x>b)/), "xb"[/(?<x>a)|(?<x>b)/, "x"], "xb".sub(/(?<x>a)|(?<x>b)/, '[\k<x>]')
p(/(?<x>a)|(?<x>b)/.match?("b"), /(?<x>.)(?<x>.)/.match("12")[:x], /(?<x>.)(?<x>.)/.match("12").named_captures)
case "2026-01".match(/(?<year>\d+)-(?<month>\d+)/)
in { year:, month: } then p [year, month]
end
begin
  "ab".match(/(?<x>a)/).begin(:y)
rescue IndexError => e
  puts e.message
end

# the last match in scan's block, after it, and after one that found nothing
"a1 b2".scan(/(?<name>[a-z])(?<number>\d)/) { p $~[:name], Regexp.last_match[:number], $1 }
p $~[:name], "c3".scan(/(?<name>[a-z])(?<number>\d)/), $~[:number]
p "abc".scan(/\d/), $~, "x1y".scan(/\d/) { |d| d }, $~.pre_match

# the group is asked for again in the pattern: any of them that fits
p %w[abb aba abc].map { |s| s.match?(/\A(?<x>a)(?<x>b)\k<x>\z/) }, %w[aa bb ab].map { |s| s.match?(/\A(?:(?<x>a)|(?<x>b))\k<x>\z/) }
# the other way to write a name; not in a class, and after a backslash that's escaped
p(/(?'x'a)|(?'x'b)/.match("b")[:x], /[(?<y>)](?<x>a)|(?<x>b)/.match("(a").named_captures, /\\(?<x>a)|(?<x>b)/.match("\\a")[:x])
m = /(?<a>a)/.match("a")
[nil, [], [:a], [:missing], [:a, :missing], [:a, :a], ["a"], 1].each do |keys|
  p m.deconstruct_keys(keys)
rescue TypeError => e
  puts e.message
end
