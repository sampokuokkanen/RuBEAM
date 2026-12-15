require "diff/lcs"

def seq(seed, n)
  x = seed
  out = []
  n.times do
    x = (x * 1103515245 + 12345) % 2147483648
    out << (x >> 16) % 26
  end
  out
end

A = seq(1, 400)
B = A.each_with_index.map { |v, i| i % 7 == 0 ? (v + 3) % 26 : v }.reject.with_index { |_, i| i % 11 == 5 }
S1 = "the quick brown fox jumps over the lazy dog " * 6
S2 = "the quick brown cat leaps over the lazy dogs " * 6

def bench(name)
  times = []
  r = nil
  7.times do
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    r = yield
    times << Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
  end
  puts "#{name.ljust(14)} #{times.sort[3].round(4)}  #{r}"
end

def lcs_n(n) = (1..n).sum { Diff::LCS.lcs(A, B).size }
def diff_n(n) = (1..n).sum { Diff::LCS.diff(A, B).flatten.size }
def sdiff_n(n) = (1..n).sum { Diff::LCS.sdiff(S1, S2).count { |c| c.action != "=" } }
def patch_n(n) = (1..n).sum { Diff::LCS.patch(A, Diff::LCS.diff(A, B)) == B ? 1 : 0 }

bench("lcs") { lcs_n(20) }
bench("diff") { diff_n(20) }
bench("sdiff strings") { sdiff_n(20) }
bench("patch") { patch_n(10) }
