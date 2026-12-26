# Concurrent's thread pools: what they take, refuse and count, and how they end.
# (What a task does shows on the outside: here, a file each)
require "concurrent"
require "tmpdir"

def pool(**options) = Concurrent::ThreadPoolExecutor.new(**options)

Dir.mktmpdir do |dir|
  one = pool(max_threads: 3, max_queue: 100, name: "files")
  20.times { |i| one.post(i, "x") { |n, s| File.write(File.join(dir, "f#{n}"), s * n) } }
  one << -> { File.write(File.join(dir, "lambda"), "") }
  p one.running?, one.name, one.max_length, one.max_queue
  p one.shutdown, one.running?
  p one.wait_for_termination(10), one.shutdown?, one.shuttingdown?
  p Dir.children(dir).size, File.size(File.join(dir, "f7")), one.scheduled_task_count, one.largest_length <= 3

  begin
    one.post { }
  rescue Concurrent::RejectedExecutionError => e
    p e.class, e.is_a?(Concurrent::Error)
  end

  # what a task raises ends with it: the pool goes on
  two = Concurrent::FixedThreadPool.new(1)
  two.post { raise "lost" }
  two.post { File.write(File.join(dir, "after"), "") }
  two.shutdown
  p two.wait_for_termination(10), File.exist?(File.join(dir, "after"))
end

# one at work and one waiting: there's no room for a third
%i[abort discard caller_runs].each do |policy|
  full = pool(max_threads: 1, max_queue: 1, fallback_policy: policy)
  2.times { full.post { sleep } }
  p full.queue_length, full.remaining_capacity, full.can_overflow?
  begin
    p full.post(policy) { |x| p [:ran, x] }
  rescue Concurrent::RejectedExecutionError
    puts "rejected"
  end
  full.shutdown
  p full.shuttingdown?, full.wait_for_termination(0.05)
  p full.kill, full.wait_for_termination(5), full.shutdown?
end

many = Concurrent::CachedThreadPool.new
started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
40.times { many.post { sleep 0.1 } }
many.shutdown
p many.wait_for_termination(10), Process.clock_gettime(Process::CLOCK_MONOTONIC) - started < 2

begin
  pool(max_threads: 1, fallback_policy: :nope)
rescue ArgumentError => e
  puts e.message
end

begin
  pool(max_threads: 1).post
rescue ArgumentError => e
  puts e.message
end
