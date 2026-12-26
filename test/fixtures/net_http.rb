# net/http against a server of its own, and what it asks of URI
require "net/http"
require "socket"
server = TCPServer.new("127.0.0.1", 0)
port = server.addr[1]
Thread.new do
  while (s = server.accept)
    Thread.new(s) do |c|
      while (line = c.gets)
        verb, path, = line.split(" ")
        headers = {}
        while (h = c.gets) && h != "\r\n"
          k, v = h.chomp.split(": ", 2)
          headers[k.downcase] = v
        end
        body = c.read(headers["content-length"].to_i)
        case path
        when "/chunked"
          c.write("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n")
        when "/moved"
          c.write("HTTP/1.1 302 Found\r\nLocation: /\r\nContent-Length: 0\r\n\r\n")
        when "/slow"
          sleep 1
          c.write("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        when "/close"
          c.write("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nuntil the end")
          c.close
          break
        else
          text = "#{verb} #{path} #{headers["x-test"]} #{body}"
          c.write("HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nX-A: 1\r\nContent-Length: #{text.bytesize}\r\n\r\n#{text}")
        end
      end
    end
  end
end
base = "http://127.0.0.1:#{port}"
p Net::HTTP.get(URI("#{base}/a?b=1"))
r = Net::HTTP.get_response(URI("#{base}/x"))
p r.code, r.class, r["x-a"], r.content_type, r.body
r = Net::HTTP.post(URI("#{base}/p"), "héllo", "X-Test" => "yes")
p r.body.force_encoding("UTF-8")
Net::HTTP.start("127.0.0.1", port) do |http|
  p http.get("/1").body, http.get("/chunked").body, http.get("/moved").code
  req = Net::HTTP::Put.new("/put")
  req.body = "z" * 100_000
  p http.request(req).body.size
  req = Net::HTTP::Post.new("/form")
  req.set_form_data("a" => "1 2", "b" => "é")
  p http.request(req).body
  p http.started?
end
p Net::HTTP.get(URI("#{base}/close"))
got = []
Net::HTTP.start("127.0.0.1", port) { |h| h.request_get("/chunked") { |res| res.read_body { |part| got << part } } }
p got.join
begin
  h = Net::HTTP.new("127.0.0.1", port)
  h.read_timeout = 0.2
  h.max_retries = 0
  h.get("/slow")
rescue Net::ReadTimeout => e
  p e.class
end
begin
  Net::HTTP.get(URI("http://127.0.0.1:1/"))
rescue SystemCallError => e
  puts e.message
end
u = URI("http://example.com/a")
[{}, { "http_proxy" => "http://p:1" }, { "http_proxy" => "" }, { "http_proxy" => "http://p:1", "no_proxy" => "example.com" }, { "http_proxy" => "http://p:1", "no_proxy" => "ample.com,.com:81" },
 { "http_proxy" => "http://p:1", "no_proxy" => ".com:80" }, { "http_proxy" => "http://p:1", "REQUEST_METHOD" => "GET" }, { "https_proxy" => "http://p:1" }].each { |e| p u.find_proxy(e)&.to_s }
p URI("http://127.0.0.1/").find_proxy({ "http_proxy" => "http://p:1" }), URI("http://10.1.2.3/").find_proxy({ "http_proxy" => "http://p:1", "no_proxy" => "10.0.0.0/8" })
u = URI("HTTP://us%20er:p%40w@Ex.COM:8080")
p u.authority, u.origin, URI("https://a.b/c").origin, u.normalize.to_s, u.decoded_user, u.decoded_password, u.hierarchical?, URI("mailto:a@b").hierarchical?, u.absolute, URI === u
