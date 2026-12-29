defmodule RuBEAM.TlsTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  # What differs from CRuby (test/fixtures/tls.rb has what doesn't)
  @source ~S"""
  require "openssl"
  require "net/http"
  require_relative "tls/certs"
  def try(label)
    puts "#{label}: #{yield.inspect}"
  rescue OpenSSL::SSL::SSLError, NotImplementedError, IOError => e
    puts "#{label}: #{e.class} #{e.message}"
  end
  tcp = TCPServer.new("127.0.0.1", 0)
  port = tcp.addr[1]
  server = OpenSSL::SSL::SSLServer.new(tcp, Certs.context(:cn_only))
  Thread.new { loop { begin; server.accept; rescue OpenSSL::SSL::SSLError; next; end } }
  connect = lambda do |**options|
    c = OpenSSL::SSL::SSLContext.new
    c.set_params(cert_store: Certs.trusting(:ca), **options)
    s = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", port), c)
    s.hostname = "localhost"
    s.connect
  end
  try("a name in CN only") { connect.() }
  try("a callback") { connect.(verify_callback: ->(ok, _) { ok }) }
  try("no callback") { connect.(verify_callback: nil, verify_hostname: false).ssl_version }
  try("a group of ciphers") { connect.(ciphers: "HIGH") }
  try("old versions") { connect.(max_version: :TLS1_1) }
  try("signing") { Certs.key(:server).sign("SHA256", "x") }
  try("making a certificate") { OpenSSL::X509::Certificate.new }
  try("the key") { Certs.key(:server) }

  # what somebody in between adds to the plain part isn't taken for what came encrypted
  early = TCPServer.new("127.0.0.1", 0)
  Thread.new { c = early.accept; c.write("220 go\r\nQUIT\r\n"); sleep }
  s = TCPSocket.new("127.0.0.1", early.addr[1])
  s.gets
  try("data before the handshake") { OpenSSL::SSL::SSLSocket.new(s, OpenSSL::SSL::SSLContext.new).connect }

  # closing doesn't wait for a handshake that nobody answers
  s = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", early.addr[1]), OpenSSL::SSL::SSLContext.new)
  p s.connect_nonblock(exception: false)
  try("a write meanwhile") { s.write("x") }
  p s.to_io.wait_readable(0.05)
  s.close
  p s.closed?, s.to_io.closed?
  try("afterwards") { s.write("x") }
  """

  test "says so when it can't, and takes no less care than CRuby" do
    file = Path.expand("fixtures/tls_#{System.unique_integer([:positive])}.rb", __DIR__)
    File.write!(file, @source)
    on_exit(fn -> File.rm(file) end)

    assert capture_io(fn -> RuBEAM.CLI.run_file(file, %{mode: :compile, load_path: []}) end) == """
           a name in CN only: OpenSSL::SSL::SSLError SSL_connect: certificate verify failed (hostname mismatch)
           a callback: NotImplementedError OpenSSL::SSL::SSLContext#verify_callback= isn't supported under RuBEAM: use verify_mode or a cert_store
           no callback: "TLSv1.3"
           a group of ciphers: NotImplementedError RuBEAM takes ciphers= by their names, not "HIGH"
           old versions: OpenSSL::SSL::SSLError no protocols available: RuBEAM speaks TLS 1.2 and 1.3
           signing: NotImplementedError OpenSSL::PKey#sign: signing, encrypting and making keys (EC, RSA) aren't supported under RuBEAM yet
           making a certificate: NotImplementedError RuBEAM reads certificates and doesn't make them: OpenSSL::X509::Certificate.new takes one's PEM or DER
           the key: #<OpenSSL::PKey::EC>
           data before the handshake: OpenSSL::SSL::SSLError SSL_connect: the other side sent data before the handshake
           :wait_readable
           a write meanwhile: IOError the TLS handshake on this socket isn't over yet
           nil
           true
           true
           afterwards: IOError closed stream
           """
  end
end
