# `/(?<name>…)/ =~ s` sets local variables
def column(field)
  if field == "all"
    :all
  elsif /\A(?<table>\w+)\.(?<name>\w+)\z/ =~ field
    [table, name]
  else
    [field, table]
  end
end
p column("rooms.id"), column("all"), column("zz")

def year(s)
  return unless /(?<year>\d{4})-(?<month>\d\d)/ =~ s
  [1].map { year.to_i + month.to_i }
end
p year("2026-12"), year("none")

if /(?<a>.)(?<b>.)?/ =~ "x"
  p a, b, $~[:a]
end
p((/(?<at>b)/ =~ "abc"), at)
# not with a regexp that isn't a literal, or on the right
r = /(?<other>b)/
r =~ "abc"
p defined?(other)
"abc" =~ /(?<other2>b)/
p defined?(other2)
