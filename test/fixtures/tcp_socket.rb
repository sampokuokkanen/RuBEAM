# TCPSocket and TCPServer, in one program: both ends of a connection
require "socket"

def try(name)
  yield
  puts "#{name}: nothing raised"
rescue => e
  puts "#{name}: #{e.class}: #{e.message}"
end

try("refused") { TCPSocket.new("127.0.0.1", 1) }
try("refused, Socket.tcp") { Socket.tcp("127.0.0.1", 1) }
begin
  TCPSocket.new("nope.invalid", 80)
rescue SocketError => e
  p e.class
end

server = TCPServer.new("127.0.0.1", 0)
port = server.addr[1]
p server.addr[0], server.addr[3], port > 0
client = TCPSocket.new("127.0.0.1", port)
other = server.accept
p client.class, client.is_a?(IO), client.peeraddr[1] == port, other.peeraddr[1] == client.addr[1]

p client.read_nonblock(5, exception: false)
try("read_nonblock") { client.read_nonblock(5) }
p other.write("héllo\nworld\r\nrest"), client.wait_readable(1).equal?(client)
x = +"old"
p client.read_nonblock(3, x), x
line = client.gets
p line, client.gets(chomp: true), client.read(2)
p client.wait_readable(1) ? client.readpartial(100) : nil
p client.wait_readable(0.05), client.wait_writable(1).equal?(client)

client.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
client.print("a", "b")
client.puts("c", 1)
client << "d" << 2 << "\n"
p client.write("é", "f\n"), client.write_nonblock("gh\n")
client.close_write
p other.gets, other.readline(chomp: true), other.read.bytesize, other.gets, other.read, other.read(3), other.eof?
other.puts "last"
other.close
p client.each_line.to_a, client.eof?
try("readpartial") { client.readpartial(5) }
try("readline") { client.readline }
try("read_nonblock at the end") { client.read_nonblock(5) }
p client.read_nonblock(5, exception: false)
p client.closed?, client.close, client.closed?, client.close
try("write, closed") { client.write("x") }
try("gets, closed") { client.gets }

# echoed by a thread, in a block
t = Thread.new do
  s = server.accept
  while (l = s.gets)
    s.write(l.upcase)
  end
  s.close
end
TCPSocket.open("127.0.0.1", port) do |s|
  s.write("one\ntwo\n")
  p s.gets, s.gets
  big = "x" * 300_000
  s.write(big + "\n")
  p s.gets.size
end
t.join
server.close
p server.closed?
begin
  TCPSocket.new("127.0.0.1", port)
rescue SystemCallError => e
  p e.class
end

server = TCPServer.new("127.0.0.1", 0)
client = TCPSocket.new("127.0.0.1", server.addr[1])
other = server.accept
client.timeout = 0.1
try("gets, timeout") { client.gets }
other.write("a line\n")
p client.gets, client.timeout
