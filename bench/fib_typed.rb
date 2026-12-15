# Same as fib.rb, with an rbs-inline signature (a comment, so Ruby ignores it).
#: (Integer) -> Integer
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
