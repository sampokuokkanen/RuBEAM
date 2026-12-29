# Addrinfo: the addresses of a host, as libraries that check where a request goes ask for them
require "socket"

a = Addrinfo.getaddrinfo("127.0.0.1", 80, nil, :STREAM)
p a, a[0].ip_address, a[0].ip_port, a[0].ip?, a[0].ipv4?, a[0].ipv6?, a[0].socktype, a[0].protocol
p a[0].inspect_sockaddr, a[0].ip_unpack, a[0].ipv4_loopback?, a[0].ipv4_private?, a[0].afamily == Socket::AF_INET
p Addrinfo.getaddrinfo("localhost", 80, :INET, :STREAM, timeout: 5).map(&:ip_address)
p Addrinfo.getaddrinfo("localhost", 80, Socket::AF_INET, Socket::SOCK_STREAM)
p Addrinfo.tcp("::1", 443), Addrinfo.tcp("10.1.2.3", 80).ipv4_private?, Addrinfo.udp("127.0.0.1", 53), Addrinfo.ip("::1")
begin
  Addrinfo.getaddrinfo("nope.invalid", 80, nil, :STREAM)
rescue SocketError => e
  puts e.class
end

# services by name, numbers as strings, and an address in another spelling
p Addrinfo.tcp("127.0.0.1", "http").ip_port, Addrinfo.tcp("127.0.0.1", "8080").ip_port, Addrinfo.getaddrinfo("127.0.0.1", nil, nil, :STREAM)[0].ip_port
long = Addrinfo.tcp("0:0:0:0:0:0:0:1", 80)
p long.ip_address, long.ipv6_loopback?, long.inspect_sockaddr
[-> { Addrinfo.tcp("127.0.0.1", "nosuchservice") }, -> { Addrinfo.getaddrinfo("127.0.0.1", 80, nil, :STREAM, Socket::IPPROTO_UDP) }].each do |x|
  x.call
rescue SocketError => e
  puts e.class
end
p Addrinfo.getaddrinfo(nil, 80, :INET6, :STREAM).map(&:ip_address), Addrinfo.getaddrinfo(nil, 80, :INET, :STREAM).map(&:ip_address), Addrinfo.tcp("127.0.0.1", "+80").ip_port
