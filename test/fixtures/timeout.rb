require "timeout"

p Timeout.timeout(5) { |s| s }, Timeout.timeout(nil) { 1 }, Timeout.timeout(0) { 2 }
p Timeout::Error.ancestors.include?(RuntimeError)

def try
  yield
rescue => e
  puts "#{e.class}: #{e.message}"
end

try { Timeout.timeout(0.02) { sleep 5 } }
try { Timeout.timeout(0.02) { sleep } }
try { Timeout.timeout(0.02, ArgumentError) { sleep 5 } }
try { Timeout.timeout(0.02, ArgumentError, "too slow") { sleep 5 } }
try { Timeout.timeout(-1) { 1 } }
try { Timeout.timeout(1) { raise "mine" } }

# the block's own rescue doesn't take it
try do
  Timeout.timeout(0.02) do
    sleep 5
  rescue => e
    puts "not here: #{e.class}"
  end
end

# one in another: whose time is over
try { Timeout.timeout(5) { Timeout.timeout(0.02) { sleep 5 } } }
r = Timeout.timeout(5) do
  Timeout.timeout(0.02) { sleep 5 }
rescue Timeout::Error
  "the inner one"
end
p r
try do
  Timeout.timeout(0.02) do
    Timeout.timeout(5) { sleep 5 }
  rescue Timeout::Error
    puts "not the inner one"
  end
end

# what waits: a queue, a thread, a computation that ends late
try { Timeout.timeout(0.02) { Queue.new.pop } }
try { Timeout.timeout(0.02) { Thread.new { sleep 5 }.join } }
try do
  Timeout.timeout(0.02) do
    x = 0
    ends = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.4
    x += 1 while Process.clock_gettime(Process::CLOCK_MONOTONIC) < ends
  end
end

# after it, waits are as long as they say
n = 0
Timeout.timeout(1) { n += 1 }
sleep 0.03
p n
