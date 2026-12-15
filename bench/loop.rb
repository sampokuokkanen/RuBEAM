# Tight while loop over integers. The loop lives in a method called 100 times:
# YJIT compiles a method only after repeated calls and has no on-stack replacement,
# so a single long top-level loop would never be JIT-compiled at all.
def work(n, acc)
  i = 0
  while i < n
    acc = (acc + i * i) % 1_000_003
    i += 1
  end
  acc
end

t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
acc = 0
k = 0
while k < 100
  acc = work(300_000, acc)
  k += 1
end
p acc
warn format("time %.3f", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
