# `require "socket"` for RuBEAM: TCP and UNIX connections and TCP servers, on OTP's
# gen_tcp (RuBEAM::Native::Tcp), and the constants and errors libraries refer
# to. A connection is what its handle names: copies of a socket, and other
# threads and requests, share it.
class SocketError < StandardError; end

class IO
  class TimeoutError < IOError; end
  module WaitReadable; end
  module WaitWritable; end

  class EAGAINWaitReadable < Errno::EAGAIN
    include WaitReadable
  end

  class EAGAINWaitWritable < Errno::EAGAIN
    include WaitWritable
  end
end

class BasicSocket < IO
  attr_accessor :sync

  def self.__open(handle)
    s = allocate
    s.__handle = handle
    s
  end

  def __handle=(handle)
    @tcp = handle
    @sync = true
  end

  def __tcp = @tcp

  # (kept with the handle: it's for every copy, as the one in an SSLSocket)
  def timeout = __native__(:Tcp, :timeout, @tcp)
  def timeout=(seconds)
    raise TypeError, "can't convert #{seconds.class} into time interval" unless seconds.nil? || seconds.is_a?(Numeric)
    raise ArgumentError, "time interval must not be negative" if seconds && seconds < 0
    __native__(:Tcp, :set_timeout, @tcp, seconds)
  end

  def inspect = "#<#{self.class}:#{closed? ? "(closed)" : "fd #{fileno}"}>"
  def to_io = self
  def fileno = object_id
  def closed? = __native__(:Tcp, :closed, @tcp)
  def binmode = self
  def fsync = 0
  def flush = self
  def tty? = false
  alias isatty tty?

  def close
    __native__(:Tcp, :close, @tcp)
  end

  def shutdown(how = :RDWR)
    side = { :RD => :read, :SHUT_RD => :read, 0 => :read, :WR => :write, :SHUT_WR => :write, 1 => :write }[how] || :both
    __native__(:Tcp, :shutdown, @tcp, side)
    0
  end

  def close_write = __native__(:Tcp, :shutdown, @tcp, :write)
  def close_read = __native__(:Tcp, :shutdown, @tcp, :read)

  # (Nagle's algorithm and keepalive; buffer sizes and timers are the system's)
  def setsockopt(level, name = nil, value = nil)
    on = value == true || (value.is_a?(Integer) && value != 0)
    if level == Socket::IPPROTO_TCP && name == Socket::TCP_NODELAY
      __native__(:Tcp, :option, @tcp, :nodelay, on)
    elsif level == Socket::SOL_SOCKET && name == Socket::SO_KEEPALIVE
      __native__(:Tcp, :option, @tcp, :keepalive, on)
    end
    0
  end

  def wait_readable(timeout = nil) = __native__(:Tcp, :readable, @tcp, timeout && Float(timeout)) ? self : nil
  # (a write waits by itself until the system takes the data)
  def wait_writable(timeout = nil) = closed? ? raise(IOError, "closed stream") : self

  def wait(timeout = nil, mode = :read)
    mode.to_s.include?("w") ? wait_writable(timeout) : wait_readable(timeout)
  end

  def read_nonblock(max, buffer = nil, exception: true)
    data = __native__(:Tcp, :read_some, @tcp, max, 0)
    if data == :wait_readable
      return data unless exception
      raise IO::EAGAINWaitReadable, "read would block"
    end
    raise EOFError, "end of file reached" if data.nil? && exception
    buffer.replace(data || "") if buffer
    data
  end

  # what comes within the time: :wait_readable when nothing did, nil at the end
  def __read_within(max, timeout) = __native__(:Tcp, :read_some, @tcp, max, timeout && Float(timeout))

  def readpartial(max, buffer = nil)
    data = __some(max)
    raise EOFError, "end of file reached" if data.nil?
    buffer.replace(data) if buffer
    data
  end

  def recv(max, _flags = 0) = __some(max)

  # (seconds, or what counts them, like ActiveSupport's 5.seconds)
  def __timeout = (t = timeout) && Float(t)

  def __some(max)
    data = __native__(:Tcp, :read_some, @tcp, max, __timeout)
    data == :wait_readable ? raise(IO::TimeoutError, "Blocking operation timed out!") : data
  end

  def read(length = nil, buffer = nil)
    data = __native__(:Tcp, :read, @tcp, length, __timeout)
    buffer.replace(data || "") if buffer
    data
  end

  def gets(separator = "\n", limit = nil, chomp: false)
    if separator.is_a?(Integer)
      limit = separator
      separator = "\n"
    end
    line = if separator.nil?
      all = limit ? __native__(:Tcp, :read, @tcp, limit, __timeout) : __native__(:Tcp, :read, @tcp, nil, __timeout)
      all == "" ? nil : all
    else
      __native__(:Tcp, :gets, @tcp, separator == "" ? "\n\n" : separator, limit, __timeout)
    end
    chomp && line ? line.chomp(separator || "\n") : line
  end

  def readline(separator = "\n", limit = nil, chomp: false)
    gets(separator, limit, chomp: chomp) || raise(EOFError, "end of file reached")
  end

  def each_line(separator = "\n", chomp: false)
    return to_enum(:each_line, separator, chomp: chomp) unless block_given?
    while (line = gets(separator, chomp: chomp))
      yield line
    end
    self
  end
  alias each each_line

  def readlines(separator = "\n", chomp: false) = each_line(separator, chomp: chomp).to_a
  def getbyte = read(1)&.getbyte(0)
  def readbyte = getbyte || raise(EOFError, "end of file reached")

  def getc
    byte = read(1)
    return byte if byte.nil? || byte.getbyte(0) < 0x80
    byte + read(byte.getbyte(0) >= 0xF0 ? 3 : byte.getbyte(0) >= 0xE0 ? 2 : 1).to_s
  end

  def ungetbyte(byte) = __native__(:Tcp, :unread, @tcp, byte.is_a?(Integer) ? byte.chr : byte)
  def ungetc(char) = ungetbyte(char)

  def eof?
    data = __some(1)
    __native__(:Tcp, :unread, @tcp, data) if data
    data.nil?
  end
  alias eof eof?

  def write(*strings) = strings.sum { |s| __native__(:Tcp, :write, @tcp, s.to_s) }
  def write_nonblock(string, exception: true) = write(string)
  def syswrite(string) = write(string)
  # (an alias: a `def send` in the program leaves every `x.send(:name)` to be looked up as it runs, see RuBEAM.Sent)
  def __rubeam_socket_send(string, _flags = 0, *) = write(string)
  alias_method :send, :__rubeam_socket_send

  def print(*items)
    write(items.join)
    nil
  end

  def puts(*items)
    lines = items.flatten.map { |i| i.to_s.end_with?("\n") ? i.to_s : "#{i}\n" }
    write(lines.empty? ? "\n" : lines.join)
    nil
  end

  def printf(format, *items) = print(format(format, *items))

  def <<(item)
    write(item)
    self
  end
end

class IPSocket < BasicSocket
  def self.getaddress(host)
    __native__(:Server, :addresses, host).first ||
      raise(Socket::ResolutionError, "getaddrinfo: nodename nor servname provided, or not known")
  end

  # ["AF_INET", port, host, address]
  def addr(_reverse = nil) = __named(__native__(:Tcp, :name, @tcp, :local))
  def peeraddr(_reverse = nil) = __named(__native__(:Tcp, :name, @tcp, :peer))
  def __named(name) = [name[0], name[1], name[2], name[2]]
end

class TCPSocket < IPSocket
  def self.open(*args, **opts)
    s = new(*args, **opts)
    return s unless block_given?
    begin
      yield s
    ensure
      s.close
    end
  end

  # (libraries ask for its parameters as they load: net/protocol)
  def initialize(host, port, local_host = nil, local_port = nil, resolv_timeout: nil, connect_timeout: nil, open_timeout: nil)
    self.__handle = Socket.__connect(host, port, local_host, local_port, open_timeout || connect_timeout, "#{host.inspect} port #{port}")
  rescue Errno::ETIMEDOUT => e
    raise e if open_timeout.nil? && connect_timeout.nil?
    raise IO::TimeoutError, "user specified timeout for #{host}:#{port}"
  end
end

class TCPServer < TCPSocket
  def initialize(host = nil, port = nil)
    host, port = nil, host if port.nil?
    @listening = [host, port]
    self.__handle = Socket.__checked(__native__(:Tcp, :listen, host, port.to_i, 128), "bind(2)", "#{host.inspect} port #{port}")
  end

  def listen(_backlog) = 0
  def accept
    handle = __native__(:Tcp, :accept, @tcp, __timeout) || raise(IO::TimeoutError, "Blocking operation timed out!")
    TCPSocket.__open(Socket.__checked(handle, "accept(2)", "the server"))
  end

  def accept_nonblock(exception: true)
    handle = __native__(:Tcp, :accept, @tcp, 0)
    return TCPSocket.__open(Socket.__checked(handle, "accept(2)", "the server")) if handle
    return :wait_readable unless exception
    raise IO::EAGAINWaitReadable, "accept(2) would block"
  end

  def wait_readable(_timeout = nil) = raise(NotImplementedError, "RuBEAM can't wait for a TCPServer's next connection without taking it: call accept, in a thread")
end

class UDPSocket < IPSocket
  def initialize(*) = raise(NotImplementedError, "UDP isn't supported under RuBEAM yet")
end

class UNIXSocket < BasicSocket
  def self.open(path)
    s = new(path)
    return s unless block_given?
    begin
      yield s
    ensure
      s.close
    end
  end

  attr_reader :path

  def initialize(path)
    @path = path
    self.__handle = Socket.__checked(__native__(:Tcp, :connect_unix, path), "connect(2)", path)
  end
end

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
  SOL_SOCKET = 0xffff
  SO_KEEPALIVE = 8
  SO_REUSEADDR = 4
  TCP_NODELAY = 1

  class ResolutionError < SocketError; end

  def self.gethostname = __native__(:Server, :hostname)

  def self.tcp(host, port, local_host = nil, local_port = nil, connect_timeout: nil, resolv_timeout: nil, open_timeout: nil, fast_fallback: true)
    s = __open(__connect(host, port, local_host, local_port, open_timeout || connect_timeout, "#{host}:#{port}"))
    return s unless block_given?
    begin
      yield s
    ensure
      s.close
    end
  end

  def self.__connect(host, port, local_host, local_port, timeout, label)
    handle = __native__(:Tcp, :connect, host.to_s.empty? ? "127.0.0.1" : host.to_s, port.to_i, local_host, local_port&.to_i, timeout && Float(timeout))
    raise Errno::ETIMEDOUT, "user specified timeout for #{host}:#{port}" if handle == :timeout && timeout
    __checked(handle, "connect(2)", label)
  end

  # a handle, or the exception its error is
  def self.__checked(handle, call, label)
    case handle
    when Symbol
      raise ResolutionError, "getaddrinfo(3): nodename nor servname provided, or not known" if handle == :nxdomain
      raise Errno::ETIMEDOUT, "#{call} for #{label}" if handle == :timeout
      raise IOError, "closed stream" if handle == :closed
      name = handle.to_s.upcase
      raise Object.const_defined?("Errno::#{name}") ? Object.const_get("Errno::#{name}") : SocketError, "#{call} for #{label}"
    else
      handle
    end
  end
end

# An IP address with its port: what name resolution answers. Those of UNIX sockets,
# and connecting by one, aren't here.
class Addrinfo
  attr_reader :ip_address, :ip_port, :afamily, :socktype, :protocol, :canonname

  def self.getaddrinfo(host, port, family = nil, socktype = nil, protocol = nil, flags = nil, timeout: nil)
    wanted = __constant(family, "AF_")
    type = __constant(socktype, "SOCK_")
    raise NotImplementedError, "Addrinfo.getaddrinfo on RuBEAM needs its socket type, :STREAM or :DGRAM" if type == 0
    raise NotImplementedError, "Addrinfo.getaddrinfo on RuBEAM takes no flags (#{flags})" unless flags.nil? || flags == 0
    raise Socket::ResolutionError, "getaddrinfo: ai_socktype not supported" unless [nil, 0, { 1 => 6, 2 => 17 }[type]].include?(protocol)
    port = __port(port, type)
    look_up = -> { host ? __native__(:Server, :addresses, host) : ["::1", "127.0.0.1"] }
    found = timeout ? __within(timeout, "#{host}:#{port}", &look_up) : look_up.call
    found = found.map { |ip| new([ip.include?(":") ? "AF_INET6" : "AF_INET", port, host, ip], nil, type, protocol || 0) }
    found = found.select { |a| a.afamily == wanted } unless wanted == 0
    raise Socket::ResolutionError, "getaddrinfo: nodename nor servname provided, or not known" if found.empty?
    found
  end

  def self.__within(timeout, label, &look_up)
    t = Thread.new(&look_up)
    return t.value if t.join(timeout)
    t.kill
    raise Errno::ETIMEDOUT, "user specified timeout for #{label}"
  end

  # (a number, or a service's name)
  def self.__port(port, type)
    return port.to_i unless port.is_a?(String) && !port.match?(/\A\s*([-+]?\d+)?\z/)
    __native__(:Server, :service_port, port, type == 2 ? "udp" : "tcp") ||
      raise(Socket::ResolutionError, "getaddrinfo: nodename nor servname provided, or not known")
  end

  def self.tcp(host, port) = getaddrinfo(host, port, nil, :STREAM).first
  def self.udp(host, port) = getaddrinfo(host, port, nil, :DGRAM).first
  def self.ip(host) = new(getaddrinfo(host, 0, nil, :STREAM).first.then { |a| [a.ipv6? ? "AF_INET6" : "AF_INET", 0, host, a.ip_address] })

  def self.__constant(name, prefix)
    case name
    when nil then 0
    when Integer then name
    else Socket.const_get(name.to_s.delete_prefix("PF_").delete_prefix(prefix).then { |n| prefix + n })
    end
  end

  # (["AF_INET", port, host, address], as IPSocket#addr gives it)
  def initialize(sockaddr, _family = nil, socktype = 0, protocol = 0)
    raise NotImplementedError, "Addrinfo.new on RuBEAM takes an Array like IPSocket#addr's, not a packed address" unless sockaddr.is_a?(Array)
    @afamily = Addrinfo.__constant(sockaddr[0], "AF_")
    @ip_port = sockaddr[1].to_i
    @ip_address = __native__(:Server, :canonical_address, sockaddr[3] || sockaddr[2])
    @socktype = Addrinfo.__constant(socktype, "SOCK_")
    @protocol = protocol == 0 ? { 1 => 6, 2 => 17 }.fetch(@socktype, 0) : protocol
    @name = sockaddr[2] if sockaddr[2] != @ip_address
  end

  def pfamily = @afamily
  def ip? = true
  def ipv4? = @afamily == Socket::AF_INET
  def ipv6? = @afamily == Socket::AF_INET6
  def unix? = false
  def ip_unpack = [@ip_address, @ip_port]
  def ipv4_loopback? = ipv4? && @ip_address.start_with?("127.")
  def ipv6_loopback? = @ip_address == "::1"
  def ipv4_private? = ipv4? && @ip_address.match?(/\A(10|192\.168|172\.(1[6-9]|2\d|3[01]))\./)

  def inspect_sockaddr
    return @ip_address if @ip_port == 0
    ipv6? ? "[#{@ip_address}]:#{@ip_port}" : "#{@ip_address}:#{@ip_port}"
  end

  def inspect
    kind = { 1 => " TCP", 2 => " UDP" }[@socktype]
    "#<Addrinfo: #{inspect_sockaddr}#{kind}#{" (#{@name})" if @name}>"
  end
end
