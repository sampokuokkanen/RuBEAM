require "diff/lcs"
a = %w[a b c e h j l m n p]
b = %w[b c d e f j k l m r s t]
p Diff::LCS.lcs(a, b)
p Diff::LCS.diff(a, b).map { |h| h.map(&:to_a) }
p Diff::LCS.sdiff(a, b).map(&:to_a)
p Diff::LCS.patch(a, Diff::LCS.diff(a, b)) == b
p Diff::LCS.lcs("abcxyzdef", "abcdefxyz")
