# Known weak spot: building an array with << in a loop, then indexing it.
# Arrays are immutable BEAM lists, so << copies (O(n)) and a[i] walks (O(n)).
t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
a = []
i = 0
while i < 20_000
  a << i
  i += 1
end
s = 0
i = 0
while i < 20_000
  s += a[i]
  i += 1
end
p s
warn format("time %.3f", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
