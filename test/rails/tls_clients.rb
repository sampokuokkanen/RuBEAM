# redis-client (rediss:) and net/smtp (STARTTLS, what Action Mailer sends with) over TLS
require "net/smtp"
require "redis-client"
require "tempfile"
require_relative "../fixtures/tls/certs"
CTX = Certs.context(:server)
CA = Tempfile.new("ca").tap { |f| f.write(Certs.pem(:ca)); f.flush }
def try(label)
  puts "#{label}: #{yield.inspect}"
rescue => e
  puts "#{label}: #{e.class} #{e.message[/certificate verify failed \(.*?\)/] || e.message}"
end
# redis
def redis(context)
  rs = TCPServer.new("127.0.0.1", 0)
  Thread.new { answer(rs, context) }
  rs.addr[1]
end
def answer(rs, context)
  loop do
    s = OpenSSL::SSL::SSLSocket.new(rs.accept, context)
    Thread.new(s) do |s|
      s.accept
      while (n = s.gets)
        words = n[1..].to_i.times.map { len = s.gets[1..].to_i; w = s.read(len); s.read(2); w }
        case words[0]
        when "HELLO" then s.write("%1\r\n+proto\r\n:3\r\n")
        when "ECHO" then s.write("$#{words[1].bytesize}\r\n#{words[1]}\r\n")
        when "SLOW" then sleep 1; s.write("+OK\r\n")
        else s.write("+#{words.join(" ")}\r\n")
        end
      end
    rescue OpenSSL::SSL::SSLError
      s.close
    end
  end
end
port = redis(CTX)
r = RedisClient.config(host: "localhost", port: port, ssl: true, ssl_params: { ca_file: CA.path }, timeout: 0.5, reconnect_attempts: 0).new_pool(size: 2)
try("redis") { r.call("SET", "a", 1) }
try("redis, from another thread") { 3.times.map { |i| Thread.new { r.call("ECHO", "x" * 100_000).size + i }.value } }
try("redis pipeline") { r.pipelined { |p| p.call("A"); p.call("B") } }
try("redis timeout") { begin; r.call("SLOW"); rescue RedisClient::ReadTimeoutError => e; e.class; end }
bad = RedisClient.config(host: "localhost", port: port, ssl: true, timeout: 0.5, reconnect_attempts: 0).new_client
try("redis, unknown ca") { bad.call("PING") }
# (its certificate is for localhost only)
bad = RedisClient.config(url: "rediss://127.0.0.1:#{redis(Certs.context(:rsa))}", ssl_params: { ca_file: CA.path }, timeout: 0.5, reconnect_attempts: 0).new_client
try("redis, other address") { begin; bad.call("PING"); rescue RedisClient::CannotConnectError => e; e.message[/certificate verify failed \(.*?\)/]; end }
# smtp, with STARTTLS
ms = TCPServer.new("127.0.0.1", 0)
SEEN = Queue.new
def mail(s)
  s = s.accept if s.is_a?(OpenSSL::SSL::SSLSocket)
  s.write("220 hi\r\n") unless s.is_a?(OpenSSL::SSL::SSLSocket)
  while (l = s.gets)
    case l
    when /\AEHLO/ then s.write(s.is_a?(OpenSSL::SSL::SSLSocket) ? "250 there\r\n" : "250-there\r\n250 STARTTLS\r\n")
    when /\ASTARTTLS/ then s.write("220 go\r\n"); return mail(OpenSSL::SSL::SSLSocket.new(s, CTX))
    when /\ADATA/ then s.write("354 go\r\n"); m = +""; while (x = s.gets) != ".\r\n"; m << x; end; SEEN << [s.class, m]; s.write("250 ok\r\n")
    when /\AQUIT/ then s.write("221 bye\r\n"); s.close; break
    else s.write("250 ok\r\n")
    end
  end
rescue OpenSSL::SSL::SSLError
  nil
end
Thread.new { loop { Thread.new(ms.accept) { |s| mail(s) } } }
try("smtp") do
  smtp = Net::SMTP.new("localhost", ms.addr[1], ssl_context_params: { ca_file: CA.path })
  smtp.start(helo: "me") { |m| m.send_message("Subject: x\r\n\r\nbody\r\n", "a@example.test", "b@example.test") }
  SEEN.pop
end
try("smtp, unknown ca") { Net::SMTP.start("localhost", ms.addr[1], helo: "me") { 1 } }
