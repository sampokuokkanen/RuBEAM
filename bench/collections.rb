# Functional pipeline over a large array: map/select/sum/each_slice/group_by.
t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
xs = (1..2_000_000).to_a
ys = xs.map { |x| x * 3 }.select { |x| x.odd? }
p ys.sum
p xs.each_slice(4).map { |a| a.sum }.max
p xs.first(200_000).group_by { |x| x % 7 }.map { |k, v| [k, v.size] }.sort
p (1..1_000_000).reduce(0) { |a, x| (a + x * x) % 1_000_003 }
warn format("time %.3f", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
