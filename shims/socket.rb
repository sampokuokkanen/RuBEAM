# `require "socket"` for Corundum: the constants and errors pure-Ruby code
# (ipaddr, resolv) refers to. Networking is OTP's (see corundum/server).
class SocketError < StandardError; end

class BasicSocket < IO; end
class IPSocket < BasicSocket
  def self.getaddress(host)
    __native__(:Server, :addresses, host).first ||
      raise(Socket::ResolutionError, "getaddrinfo: nodename nor servname provided, or not known")
  end
end
class TCPSocket < IPSocket; end
class TCPServer < TCPSocket; end
class UDPSocket < IPSocket; end

class Socket < BasicSocket
  AF_UNSPEC = 0
  AF_INET = 2
  AF_INET6 = 30
  PF_UNSPEC = 0
  PF_INET = 2
  PF_INET6 = 30
  SOCK_STREAM = 1
  SOCK_DGRAM = 2
  IPPROTO_TCP = 6
  IPPROTO_UDP = 17

  class ResolutionError < SocketError; end

  def self.gethostname = __native__(:Server, :hostname)
end
