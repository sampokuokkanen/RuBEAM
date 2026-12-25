require "resolv"
p Resolv.getaddresses("localhost").sort
p Resolv.getaddresses("127.0.0.1"), Resolv.getaddresses("::1"), Resolv.getaddresses("no-such-host.invalid"), Resolv.getaddresses("2130706433"), Resolv.getaddresses("127.1")
[-> { Resolv.getaddress("no-such-host.invalid") }].each { |l| begin; l.call; rescue Resolv::ResolvError => e; p e.class, e.message; end }
p Resolv::ResolvError.superclass, Resolv::ResolvTimeout.superclass
%w[1.2.3.4 256.1.1.1 1.2.3 01.2.3.4 ::1 :: fe80::1 fe80::1%en0 1:2:3:4:5:6:7:8 1:2:3:4:5:6:7 ::ffff:1.2.3.4 1::2::3 a.b 1:2:3:4:5:6:1.2.3.4 12345::1].each { |s| puts "#{s} #{Resolv::IPv4::Regex.match?(s)} #{Resolv::IPv6::Regex.match?(s)} #{Resolv::AddressRegex.match?(s)}" }
require "socket"
p IPSocket.getaddress("127.0.0.1")
begin
  IPSocket.getaddress("no-such-host.invalid")
rescue SocketError => e
  p e.class
end
