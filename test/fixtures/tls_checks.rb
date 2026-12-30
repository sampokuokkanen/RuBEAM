# TLS: what must not be trusted or sent, and sockets that several threads or a timeout are at
require "net/http"
require "openssl"
require "tempfile"
require "timeout"
require "tmpdir"
require_relative "tls/certs"

def serve(context, &block)
  tcp = TCPServer.new("127.0.0.1", 0)
  Thread.new do
    loop do
      Thread.new(tcp.accept) do |io|
        s = OpenSSL::SSL::SSLSocket.new(io, context)
        begin
          s.accept
          block ? block.call(s) : s.write("hi\n")
        rescue OpenSSL::SSL::SSLError, SystemCallError, IOError
        end
        s.close
        io.close
      end
    end
  end
  tcp.addr[1]
end

def open(port, host = "localhost", **options)
  c = OpenSSL::SSL::SSLContext.new
  c.set_params(**options)
  s = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", port), c)
  s.sync_close = true
  s.hostname = host if host
  s.connect
end

# (each Ruby words a refusal its way)
def try(label)
  puts "#{label}: #{yield.inspect}"
rescue OpenSSL::SSL::SSLError => e
  puts "#{label}: #{e.message.include?("certificate verify failed") ? "refused" : e.message}"
end

%i[no_ca no_sign_ca client_ca old_ca limited_ca any_ca odd_ca short_ca].each do |ca|
  port = serve(Certs.context(:"under_#{ca}"))
  try("under #{ca}") { open(port, cert_store: Certs.trusting(ca)).gets }
end
try("trusted itself, for clients") { open(serve(Certs.context(:self_client)), cert_store: Certs.trusting(:self_client)).gets }
{ below: :last_ca, below_clients: :ca }.each do |n, ca|
  try("under #{n}, under #{ca}") { open(serve(Certs.context(:"under_#{n}", chain: n)), cert_store: Certs.trusting(ca)).gets }
end
try("signed with SHA-1") { open(serve(Certs.context(:sha1)), cert_store: Certs.trusting(:rsa_ca)).gets }
port = serve(Certs.context(:server))
both = Certs.context(:server)
both.verify_mode = OpenSSL::SSL::VERIFY_PEER | OpenSSL::SSL::VERIFY_FAIL_IF_NO_PEER_CERT
both.cert_store = Certs.trusting(:no_ca, :self_client)
both = serve(both) { |s| s.write("in #{s.peer_cert.subject}\n") }
try("a client that's trusted itself") { open(both, cert_store: Certs.trusting(:ca), cert: Certs.cert(:self_client), key: Certs.key(:self_client)).gets }

try("a name with its last dot") { open(port, "localhost.", cert_store: Certs.trusting(:ca)).gets }
Dir.mktmpdir do |dir|
  File.write("#{dir}/ca.txt", Certs.pem(:ca))
  try("a folder without hashes for names") { open(port, ca_path: dir).gets }
end
begin
  open(port, ca_file: "/none")
rescue => e
  p e.class
end
broken = Tempfile.new("ca").tap { |f| f.write("-----BEGIN CERTIFICATE-----\nMAA=\n-----END CERTIFICATE-----\n"); f.flush }
["/none", broken.path].each do |file|
  OpenSSL::X509::Store.new.add_file(file)
rescue => e
  p e.class
end
begin
  open(port, ca_file: broken.path)
rescue => e
  p e.class
end
try("TLS 1.3 only") { open(port, cert_store: Certs.trusting(:ca), min_version: :TLS1_3).ssl_version }

# nothing goes out, or is taken, in the clear
heard = Queue.new
clear = TCPServer.new("127.0.0.1", 0)
Thread.new { loop { Thread.new(clear.accept) { |c| c.write("in the clear\n"); heard << (c.readpartial(100) rescue nil) } } }
s = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", clear.addr[1]))
try("a write before connect") { s.write("secret\n") }
try("a read") { s.gets }
s.to_io.close
p heard.pop
c = OpenSSL::SSL::SSLContext.new
c.set_params(cert_store: Certs.trusting(:other))
s = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", port), c)
s.hostname = "localhost"
begin
  s.connect
rescue OpenSSL::SSL::SSLError
  begin
    s.write("secret\n")
  rescue OpenSSL::SSL::SSLError
    puts "nothing after a refusal"
  end
end
tcp = TCPServer.new("127.0.0.1", 0)
server = OpenSSL::SSL::SSLServer.new(tcp, Certs.context(:server))
server.start_immediately = false
client = TCPSocket.new("127.0.0.1", tcp.addr[1])
client.write("clear\n")
try("a server that hasn't accepted") { server.accept.gets }

# a server that stops waiting for a handshake closes the connection
quiet = TCPSocket.new("127.0.0.1", tcp.addr[1])
server.start_immediately = true
begin
  Timeout.timeout(0.1) { server.accept }
rescue Timeout::Error => e
  p e.class
end
quiet.timeout = 5
# (OTP says goodbye first, OpenSSL just closes)
quiet.read
p :closed
some = open(serve(Certs.context(:server)) { |s| s.write("abc"); s.gets }, cert_store: Certs.trusting(:ca))
p some.pending, some.sysread(1), some.pending

# readers
slow = serve(Certs.context(:server)) { |s| 2.times { |i| sleep 0.3; s.write("#{i}\n") }; sleep 2 }
s = open(slow, cert_store: Certs.trusting(:ca))
p 2.times.map { Thread.new { s.gets } }.map { |t| t.join(5)&.value }.sort_by(&:to_s)
s = open(slow, cert_store: Certs.trusting(:ca))
s.to_io.timeout = 0.05
begin
  s.gets
rescue IO::TimeoutError => e
  p [e.class, s.timeout]
end
io = TCPSocket.new("127.0.0.1", TCPServer.new("127.0.0.1", 0).tap { |t| Thread.new { t.accept; sleep } }.addr[1])
io.timeout = 0.05
begin
  OpenSSL::SSL::SSLSocket.new(io).connect
rescue IO::TimeoutError => e
  p e.class
end
begin
  tcp = TCPServer.new("127.0.0.1", 0)
  tcp.timeout = 0.05
  tcp.accept
rescue IO::TimeoutError => e
  p e.class
end
[-1, "x"].each do |t|
  tcp.timeout = t
rescue ArgumentError, TypeError => e
  p e.class, e.message
end
silent = serve(Certs.context(:server)) { |c| c.gets; sleep 2 }
begin
  Net::HTTP.start("localhost", silent, use_ssl: true, ipaddr: "127.0.0.1", cert_store: Certs.trusting(:ca), read_timeout: 0.05, max_retries: 0) { |h| h.get("/") }
rescue Net::ReadTimeout => e
  p e.class, e.message[/\ANet::ReadTimeout with #<OpenSSL::SSL::SSLSocket/]
end

n = Certs.cert(:names).subject
p n.to_a.map { |a| [a[0], a[2]] }, n.to_s
p Certs.key(:server).to_pem.lines.first, Certs.key(:rsa).to_pem.lines.first
