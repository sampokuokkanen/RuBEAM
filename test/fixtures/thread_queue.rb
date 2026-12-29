# Thread::Queue and SizedQueue between threads: who waits, for how long, and what closing does
q = Queue.new
workers = 3.times.map { Thread.new { sum = 0; while (x = q.pop); sum += x; end; sum } }
100.times { |i| q << i }
q.close
p workers.sum(&:value), q.closed?, q.empty?, q.pop
begin
  q << 1
rescue ClosedQueueError => e
  p e.class, e.message, e.is_a?(StopIteration)
end

# a thread that waits is woken by a push, and by a close
wakeup = Thread::Queue.new
waiter = Thread.new(wakeup) { |w| [w.pop, w.pop, w.closed?] }
sleep 0.01 until wakeup.num_waiting == 1
wakeup.push(:go)
sleep 0.01 until wakeup.num_waiting == 1
wakeup.close
p waiter.value

# not for longer than its timeout
now = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
from = now.call
p Queue.new.pop(timeout: 0.1), now.call - from >= 0.1, Queue.new.pop(timeout: 0)

r = Queue.new([1, 2, 3])
p r.size, r.length, r.shift, r.deq, r.pop(true), r.pop(timeout: 0.01)
[-> { r.pop(true) }, -> { r.pop(true, timeout: 1) }, -> { Queue.new(5) }, -> { SizedQueue.new(0) }].each do |f|
  f.call
rescue ThreadError, ArgumentError, TypeError => e
  puts "#{e.class}: #{e.message}"
end
p r.push(nil).size, r.clear.size

# a full one holds back who pushes
s = SizedQueue.new(2)
s << 1 << 2
p s.max, s.push(3, timeout: 0.01)
begin
  s.push(3, true)
rescue ThreadError => e
  puts e.message
end
pusher = Thread.new { 3.upto(6) { |i| s << i }; :pushed }
p 6.times.map { s.pop }, pusher.value
s << 1 << 2
blocked = Thread.new { s << 3; :never } 
blocked.report_on_exception = false
sleep 0.01 until s.num_waiting == 1
s.close
begin
  blocked.value
rescue ClosedQueueError => e
  puts e.message
end
p s.pop, s.pop, s.pop

# the clock counts from the machine's boot: what never ran (0) is in the past
p now.() > 0, (now.() - now.()).abs < 1

# a time is a number, or what can be one
class NoTime
  def to_f = nil
end
full = SizedQueue.new(1)
full << 1
[-> { Queue.new.pop(timeout: "0") }, -> { full.push(2, timeout: "0") }, -> { sleep("1") }, -> { sleep(NoTime.new) }, -> { Queue.new.pop(timeout: NoTime.new) }, -> { Float(NoTime.new) }].each do |x|
  x.call
rescue TypeError => e
  puts e.message
end

# a join that timed out, then a kill
t = Thread.new { sleep }
p t.join(0.01), t.kill.equal?(t), t.join(1).equal?(t), t.alive?
