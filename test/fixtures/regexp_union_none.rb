# Regexp.union of nothing matches nothing
p Regexp.union([]), Regexp.union, Regexp.union([].map { |w| /#{w}/i })
none = /\b#{Regexp.union([])}\Z/i
p none, none.match?("gizmo"), Regexp.union.match?(""), "abc" =~ Regexp.union, "abc".gsub(Regexp.union([]), "-")
p Regexp.union("a.b", /c/i), Regexp.union(["x"]), Regexp.union(/x/), Regexp.union("")
