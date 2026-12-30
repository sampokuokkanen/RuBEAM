defmodule RuBEAM.TlsTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  # What differs from CRuby (test/fixtures/tls.rb has what doesn't)
  @source ~S"""
  require "openssl"
  require "net/http"
  require "tls/certs"
  def try(label)
    puts "#{label}: #{yield.inspect}"
  rescue OpenSSL::SSL::SSLError, NotImplementedError, IOError => e
    puts "#{label}: #{e.class} #{e.message}"
  end
  tcp = TCPServer.new("127.0.0.1", 0)
  port = tcp.addr[1]
  # (a thread for each: some are never shaken hands with)
  Thread.new { loop { Thread.new(tcp.accept) { |io| begin; OpenSSL::SSL::SSLSocket.new(io, Certs.context(:cn_only)).accept; rescue OpenSSL::SSL::SSLError; nil; end } } }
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

  # what a socket has already
  taken = OpenSSL::SSL::SSLContext.new
  OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", early.addr[1]), taken)
  begin
    taken.verify_mode = OpenSSL::SSL::VERIFY_PEER
  rescue => e
    puts "a context changed late: #{e.class} #{e.message}"
  end
  given = OpenSSL::SSL::SSLContext.new
  Thread.new { OpenSSL::SSL::SSLServer.new(TCPServer.new("127.0.0.1", 0), given) }.join
  %i[verify_mode ssl_version].zip([1, :TLSv1_2]).each do |name, value|
    given.__send__("#{name}=", value)
  rescue => e
    puts "given in another thread: #{e.class}"
  end
  p given
  other = taken.dup
  other.verify_mode = OpenSSL::SSL::VERIFY_PEER
  p other.verify_mode, taken.verify_mode
  try("a store's time") { Certs.trusting(:ca).time = Time.now }
  try("a result without a check") { OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", port)).connect.verify_result }
  try("a result") { connect.(verify_hostname: false).verify_result }
  try("TLS in TLS") { OpenSSL::SSL::SSLSocket.new(connect.(verify_hostname: false)) }
  twice = TCPSocket.new("127.0.0.1", port)
  OpenSSL::SSL::SSLSocket.new(twice).connect
  # (OpenSSL's own servers may have such a key at a lower security level; ours takes it at any)
  short = TCPServer.new("127.0.0.1", 0)
  Thread.new { begin; OpenSSL::SSL::SSLSocket.new(short.accept, Certs.context(:short)).accept; rescue OpenSSL::SSL::SSLError; nil; end }
  c = OpenSSL::SSL::SSLContext.new
  c.set_params(cert_store: Certs.trusting(:ca), verify_hostname: false)
  refused = OpenSSL::SSL::SSLSocket.new(TCPSocket.new("127.0.0.1", short.addr[1]), c)
  try("a short key") { refused.connect }
  try("its result") { refused.verify_result }
  try("half closed") { connect.(verify_hostname: false).close_write }
  try("two on one socket") { OpenSSL::SSL::SSLSocket.new(twice).connect }

  # (their messages are a test's own there: each Ruby words them its way)
  odd = Zlib::Inflate.new
  odd << Zlib.deflate("abc").byteslice(0, 5)
  begin; odd.finish; rescue Zlib::BufError; end
  try("after a failed finish") { odd.inflate("x") }
  try("into a buffer") { Zlib::Inflate.new.inflate("x", buffer: +"") }
  """

  test "closing again leaves nothing in the mailbox, nor waits for a handshake that starts meanwhile" do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listen)
    connect = fn -> RuBEAM.Native.Tcp.connect("127.0.0.1", port, nil, nil, 1.0) end
    h = connect.()
    for _ <- 1..3, do: assert(RuBEAM.Native.Tcp.close(h) == nil)

    {:tcp, owner, table} = h = connect.()
    # (the owner is held up as in a handshake, whose mark comes only after close has looked)
    send(owner, {:handshake, fn _ -> Process.sleep(:infinity) end})
    spawn(fn -> (Process.sleep(50); :ets.insert(table, {:socket, :handshake})) end)
    assert Task.await(Task.async(fn -> RuBEAM.Native.Tcp.close(h) end), 5000) == nil
    refute_received _
  end

  test "says so when it can't, and takes no less care than CRuby" do
    file = Path.join(System.tmp_dir!(), "rubeam_tls_#{System.unique_integer([:positive])}.rb")
    File.write!(file, @source)
    on_exit(fn -> File.rm(file) end)

    assert capture_io(fn -> RuBEAM.CLI.run_file(file, %{mode: :compile, load_path: [Path.expand("fixtures", __DIR__)]}) end) == """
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
           a context changed late: FrozenError can't modify frozen OpenSSL::SSL::SSLContext: an SSLSocket or SSLServer has it already. Set everything before you give it to one
           given in another thread: FrozenError
           given in another thread: FrozenError
           #<OpenSSL::SSL::SSLContext>
           1
           0
           a store's time: NotImplementedError RuBEAM checks certificates' dates against the clock: OpenSSL::X509::Store#time= isn't supported
           a result without a check: NotImplementedError OpenSSL::SSL::SSLSocket#verify_result on RuBEAM needs VERIFY_PEER: without it nothing is checked
           a result: 0
           TLS in TLS: NotImplementedError RuBEAM speaks TLS on a TCPSocket or UNIXSocket, not on a OpenSSL::SSL::SSLSocket
           a short key: OpenSSL::SSL::SSLError SSL_connect: certificate verify failed (certificate key too weak)
           its result: NotImplementedError OpenSSL::SSL::SSLSocket#verify_result on RuBEAM has no number for what failed: the message of the error that connect or accept raised says it
           half closed: NotImplementedError RuBEAM can't close one side of a TLS connection: tell the other side where your data ends, or close it
           two on one socket: OpenSSL::SSL::SSLError SSL_connect: another SSLSocket speaks TLS on this socket already
           after a failed finish: NotImplementedError RuBEAM's Zlib::Inflate can't go on once finish has raised: reset it
           into a buffer: NotImplementedError Zlib::Inflate#inflate(buffer:) would change a copy of it under RuBEAM: use what inflate returns
           """
  end
end
