# Recursive calls + integer arithmetic, no type annotations.
def fib(n)
  if n < 2
    n
  else
    fib(n - 1) + fib(n - 2)
  end
end

t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
p fib(32)
warn format("time %.3f", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
