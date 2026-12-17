p Regexp.last_match
"foo bar" =~ /(\w+) (\w+)/
p Regexp.last_match[1], Regexp.last_match(2), Regexp.last_match.pre_match
"a1b22".scan(/([a-z])(\d+)/) do |l, d|
  m = Regexp.last_match
  p [l, d, m.begin(0), m.end(0)]
end
