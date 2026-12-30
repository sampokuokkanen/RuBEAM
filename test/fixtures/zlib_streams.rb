# Zlib::Inflate and Zlib::Deflate piece by piece, and net/http with compressed bodies
require "zlib"
def t(l)
  p [l, yield]
rescue => e
  p [l, e.class, e.message]
end
gz = Zlib.gzip("hello world " * 10_000, level: 6); d = Zlib.deflate("abc" * 10)
i = Zlib::Inflate.new(32 + Zlib::MAX_WBITS)
t(1) { [i.inflate(gz.byteslice(0, 30)).size.class, i.total_in, i.closed?] }
t(2) { i.inflate(gz.byteslice(30, gz.bytesize)).size.positive? }
t(3) { [i.total_in == gz.bytesize, i.total_out, i.finish, i.close, i.closed?] }
t(4) { Zlib::Inflate.new.inflate("nonsense") }
t(5) { i = Zlib::Inflate.new; i.inflate(d.byteslice(0, 5)); i.finish }
t(6) { i = Zlib::Inflate.new; i << d; i.finish }
t(7) { n = 0; i = Zlib::Inflate.new(47); r = i.inflate(gz) { |c| n += c.bytesize }; [r, n, i.finish] }
t(8) { i = Zlib::Inflate.new(-15); i.inflate(d.byteslice(2, d.bytesize - 6)) }
t(9) { x = Zlib::Deflate.new; s = x.deflate("abc") + x.deflate("def", Zlib::SYNC_FLUSH); s += x.finish; x.close; [Zlib.inflate(s), x.closed?] }
t(10) { x = Zlib::Deflate.new(9, 31); x << "abc"; Zlib.gunzip(x.finish) }
t(11) { x = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS); s = x.deflate("abc" * 5, Zlib::FINISH); [x.total_in, x.total_out == s.bytesize, Zlib::Inflate.new(-15).inflate(s)] }
t(13) { i = Zlib::Inflate.new; i.close; i.inflate(d) }
t(14) { i = Zlib::Inflate.new; a = i.inflate(d); i.reset; [a, i.inflate(d), i.total_out] }
t(15) { i = Zlib::Inflate.new; [i.inflate(nil), i.finish] }
t(16) { i = Zlib::Inflate.new; i.inflate(d + "tail"); i.total_out }
t(17) { i = Zlib::Inflate.new; [i.inflate(d.byteslice(0, 5)), i.inflate(nil)] }
t(18) { x = Zlib::Deflate.new; a = x.deflate("abc") + x.deflate(nil); [Zlib.inflate(a), x.finish, x.finish] }
t(19) { x = Zlib::Deflate.new; x << "abc"; s = +""; r = x.finish { |c| s << c }; [r, Zlib.inflate(s)] }
t(20) { i = Zlib::Inflate.new; [i.inflate(d), i.finish, i.finish] }
t(21) { Zlib::Inflate.new.inflate(5) }
t(22) { Zlib::Deflate.new.deflate(5) }
t(23) { Zlib::Inflate.new(99) }
t(24) { Zlib::Deflate.new(9, 99) }
t(25) { i = Zlib::Inflate.new; i.inflate(d.byteslice(0, 4) + "\xff".b * 200) }
t(26) { x = Zlib::Deflate.new; a = x.deflate("abc", Zlib::FINISH); x.reset; [a == x.deflate("abc", Zlib::FINISH), x.total_in] }
t(27) { x = Zlib::Deflate.new; x << "abc"; a = x.flush(Zlib::NO_FLUSH); [a.bytesize, Zlib.inflate(a + x.finish)] }
t(28) { x = Zlib::Deflate.new; x.close; x.flush(Zlib::NO_FLUSH) }

require "net/http"
require "socket"
srv = TCPServer.new("127.0.0.1", 0)
BIG = (1..30_000).map(&:to_s).join(" ")
GZ = Zlib.gzip(BIG)
Thread.new do
  loop do
    Thread.new(srv.accept) do |c|
      path = c.gets.split[1]
      nil while c.gets != "\r\n"
      h = "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Encoding: "
      case path
      when "/length" then c.write("#{h}gzip\r\nContent-Length: #{GZ.bytesize}\r\n\r\n", GZ)
      when "/chunked"
        c.write("#{h}gzip\r\nTransfer-Encoding: chunked\r\n\r\n")
        GZ.b.scan(/.{1,5000}/mn) { |s| c.write("#{s.bytesize.to_s(16)}\r\n", s, "\r\n") }
        c.write("0\r\n\r\n")
      when "/end" then c.write("#{h}deflate\r\n\r\n", Zlib.deflate(BIG))
      when "/cut" then c.write("#{h}gzip\r\n\r\n", GZ.byteslice(0, 1000))
      when "/bad" then c.write("#{h}gzip\r\nContent-Length: 8\r\n\r\nnonsense")
      when "/none" then c.write("#{h}gzip\r\nContent-Length: 0\r\n\r\n")
      end
      c.close
    end
  end
end
%w[/length /chunked /end /cut /bad /none].each do |path|
  t(path) { r = Net::HTTP.get_response("127.0.0.1", path, srv.addr[1]); [r.body == BIG, r.body.size, r["content-length"], r["content-encoding"]] }
  t(path) { n = +""; Net::HTTP.start("127.0.0.1", srv.addr[1]) { |h| h.request_get(path) { |r| r.read_body { |s| n << s } } }; n == BIG }
end
