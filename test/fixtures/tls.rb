# TLS: servers and clients of OpenSSL::SSL and net/http, and what each does with a certificate it
# shouldn't take
require "net/http"
require "openssl"
require "tempfile"
require_relative "tls/certs"

CA = Tempfile.new("ca").tap { |f| f.write(Certs.pem(:ca)); f.flush }

def serve(context)
  tcp = TCPServer.new("127.0.0.1", 0)
  server = OpenSSL::SSL::SSLServer.new(tcp, context)
  Thread.new do
    loop do
      begin
        c = server.accept
      rescue OpenSSL::SSL::SSLError
        next
      end
      Thread.new(c) { |c| answer(c) }
    end
  end
  tcp.addr[1]
end

def answer(c)
  while (line = c.gets)
    length = 0
    while (h = c.gets) && h != "\r\n"
      length = h.split(": ")[1].to_i if h.downcase.start_with?("content-length")
    end
    body = c.read(length)
    text = "#{line.split[0, 2].join(" ")} #{body.bytesize} #{c.peer_cert&.subject}"
    c.write("HTTP/1.1 200 OK\r\nContent-Length: #{text.bytesize}\r\n\r\n#{text}")
  end
  c.close
end

def try(label)
  puts "#{label}: #{yield.inspect}"
rescue OpenSSL::SSL::SSLError => e
  puts "#{label}: #{e.class} #{e.message[/certificate verify failed \(.*\)|hostname ".*|alert [a-z ]+[a-z]|wrong version|no protocols/] || e.message}"
end

def get(host, port, **options)
  Net::HTTP.start(host, port, use_ssl: true, ca_file: CA.path, ipaddr: "127.0.0.1", **options) { |h| h.get("/").body }
end

port = serve(Certs.context(:server))
try("get") { get("localhost", port) }
try("post") do
  Net::HTTP.start("localhost", port, use_ssl: true, ca_file: CA.path) do |h|
    c = h.peer_cert
    [h.post("/p", "x" * 300_000).body, h.get("/2").body, c.subject.to_s, c.issuer.to_s, c.serial.to_i, c.not_after]
  end
end
try("wildcard") { get("a.example.test", port) }
try("other name") { get("other.test", port) }
try("other name, verify_hostname: false") { get("other.test", port, verify_hostname: false) }
try("address") { get("127.0.0.1", port) }
try("the system's certificates") { Net::HTTP.get(URI("https://localhost:#{port}/")) }
try("VERIFY_NONE") { get("other.test", port, verify_mode: OpenSSL::SSL::VERIFY_NONE) }
ended = serve(Certs.context(:ended))
try("ended") { get("localhost", ended) }
try("ended, any name") { get("localhost", ended, verify_hostname: false) }
try("RSA") { get("localhost", serve(Certs.context(:rsa))) }
try("a chain") { get("localhost", serve(Certs.context(:leaf, chain: :middle))) }
try("without its middle") { get("localhost", serve(Certs.context(:leaf))) }
try("a server's certificate as the CA") { get("localhost", port, ca_file: nil, cert_store: Certs.trusting(:client)) }
# (each Ruby has words of its own for these two)
refused = lambda do |name, chain = nil|
  get("localhost", serve(Certs.context(name, chain: chain)))
rescue OpenSSL::SSL::SSLError => e
  e.message.include?("certificate verify failed")
end
try("signed by one that is no CA") { refused.(:forged, :client) }
try("by another CA of the same name") { refused.(:other) }

# without net/http, which checks the name once more
bare = lambda do |host, port, trusted|
  c = OpenSSL::SSL::SSLContext.new
  c.set_params(cert_store: Certs.trusting(trusted))
  s = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", port), c)
  s.hostname = host
  s.connect
  s.write("GET /bare HTTP/1.1\r\n\r\n")
  s.readpartial(100).lines.last
end
self_signed = serve(Certs.context(:self_signed))
%w[localhost other.test 127.0.0.1 127.0.0.2].each do |host|
  try("bare #{host}") { bare.(host, port, :ca) }
  try("self signed #{host}") { bare.(host, self_signed, :self_signed) }
end
try("self signed, not trusted") { bare.("localhost", self_signed, :ca) }

both = Certs.context(:server)
both.verify_mode = OpenSSL::SSL::VERIFY_PEER | OpenSSL::SSL::VERIFY_FAIL_IF_NO_PEER_CERT
both.cert_store = Certs.trusting(:ca)
both = serve(both)
try("a client's certificate") { get("localhost", both, cert: Certs.cert(:client), key: Certs.key(:client)) }
try("none") { get("localhost", both, max_version: :TLS1_2) }

new_only = Certs.context(:server)
new_only.min_version = :TLS1_3
try("versions") { get("localhost", serve(new_only), max_version: OpenSSL::SSL::TLS1_2_VERSION) }
try("cipher") do
  c = OpenSSL::SSL::SSLContext.new
  c.max_version = :TLS1_2
  c.ciphers = "ECDHE-ECDSA-AES128-GCM-SHA256"
  s = OpenSSL::SSL::SSLSocket.open("localhost", port, context: c).connect
  [s.cipher, s.ssl_version]
end

plain = TCPServer.new("127.0.0.1", 0)
Thread.new { loop { Thread.new(plain.accept) { |c| c.readpartial(10); c.write("HTTP/1.1 400 no\r\n\r\n"); c.close } } }
try("not TLS") { get("localhost", plain.addr[1]) }
silent = TCPServer.new("127.0.0.1", 0)
try("open_timeout") do
  t = Time.now
  begin
    get("localhost", silent.addr[1], open_timeout: 0.3)
  rescue Net::OpenTimeout => e
    [e.class, Time.now - t < 5]
  end
end
gone = TCPServer.new("127.0.0.1", 0)
Thread.new { loop { gone.accept.close } }
try("closed") do
  get("localhost", gone.addr[1])
rescue Errno::ECONNRESET, OpenSSL::SSL::SSLError
  :refused
end

try("nonblock") do
  s = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", port))
  s.hostname = "localhost"
  waits = 0
  while s.connect_nonblock(exception: false) == :wait_readable
    waits += 1
    s.to_io.wait_readable(5)
  end
  s.write("GET /n HTTP/1.1\r\n\r\n")
  [waits > 0, s.gets, s.gets, s.gets, s.read_nonblock(100), s.read_nonblock(5, exception: false)]
end

c = Certs.cert(:server)
p c.to_pem == Certs.pem(:server), c.subject.to_a.map { |a| a[0, 2] }, c.version, c.not_before
p c.check_private_key(Certs.key(:server)), c.check_private_key(Certs.key(:client)), Certs.key(:rsa).private?
p OpenSSL::X509::Certificate.load(Certs.pem(:leaf) + Certs.pem(:middle)).map { |x| x.subject.to_s }
[-> { OpenSSL::PKey.read("no key") }, -> { OpenSSL::X509::Certificate.new("none") }, -> { OpenSSL::SSL::SSLContext.new.add_certificate(c, Certs.key(:client)) }].each do |f|
  f.call
rescue => e
  p e.class
end
