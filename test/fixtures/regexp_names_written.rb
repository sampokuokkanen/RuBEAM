# A name given to several groups, next to what only looks like a group
p(/\\(?<a>x)|(?<a>y)/.match("\\x")[:a])
p(/[(?<b>]\d(?<a>x)|(?<a>y)/.match("<5x")[:a], /(?#(?<b>)(?<a>x)|(?<a>y)/.match("y")[:a])
m = /(?<a>x) # (?<no>
  |(?<a>y)(?<b>z)/x.match("yz")
p m[:a], m[:b], m.names
p(/\(?<a>|(?<a>q)|(?<a>r)/.match("r")[:a], /(?<é>x)|(?<é>y)/.match("y")["é"])
p(/(?<=a)(?<c>b)|(?<!b)(?<c>c)/.match("ab")[:c], /(?<a>x)|(?<a>y)/.named_captures)
