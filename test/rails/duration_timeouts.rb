# ActiveSupport's durations as timeouts: 5.seconds, wherever Ruby takes a number of seconds
require "active_support"
require "active_support/core_ext/numeric/time"
require "net/http"
require "timeout"

queue = Thread::Queue.new
p queue.pop(timeout: 0.01.seconds)
full = SizedQueue.new(1)
full << 1
p full.push(2, timeout: 0.01.seconds)
sleeper = Thread.new { sleep 0.2.seconds; :done }
p sleeper.join(0.01.seconds), sleeper.join(5.seconds).value
begin
  Timeout.timeout(0.05.seconds) { sleep 1.second }
rescue Timeout::Error => late
  puts late.class
end

server = TCPServer.new("127.0.0.1", 0)
port = server.addr[1]
answers = ["Pong", nil]
Thread.new do
  while (s = server.accept)
    nil until s.gets == "\r\n"
    (body = answers.shift) ? s.write("HTTP/1.1 200 OK\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}") : sleep(1)
    s.close
  end
end
get = lambda do |read_timeout|
  http = Net::HTTP.new("127.0.0.1", port, nil)
  http.open_timeout = 7.seconds
  http.read_timeout = read_timeout
  http.max_retries = 0
  http.request(Net::HTTP::Get.new("/")).body
rescue Net::ReadTimeout => slow
  slow.class
end
p get.(7.seconds), get.(0.1.seconds)

client = TCPSocket.new("127.0.0.1", port, open_timeout: 5.seconds)
client.timeout = 0.05.seconds
begin
  client.gets
rescue IO::TimeoutError => silent
  puts silent.class
end
p client.timeout
