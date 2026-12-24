# Talks to bench/cable/app.rb on PORT as browsers would, and prints what each
# hears. Run by CRuby against either server: test/cable/chat.out is Puma's.
require "socket"
require "json"
require "net/http"

PORT = Integer(ENV.fetch("PORT"))

class Client
  attr_reader :status, :headers

  def initialize(name, query = "user=#{name}", origin: "http://ok.test", protocols: "actioncable-v1-json, actioncable-unsupported")
    @name = name
    @io = TCPSocket.new("127.0.0.1", PORT)
    @io.write("GET /cable?#{query} HTTP/1.1\r\nHost: 127.0.0.1:#{PORT}\r\nConnection: keep-alive, Upgrade\r\nUpgrade: websocket\r\n" \
              "Origin: #{origin}\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n" \
              "#{"Sec-WebSocket-Protocol: #{protocols}\r\n" if protocols}\r\n")
    @status = @io.gets[/\d{3}/].to_i
    @headers = {}
    while (l = @io.gets&.chomp) && l != ""
      k, v = l.split(": ", 2)
      @headers[k.downcase] = v
    end
  end

  def frame(op, data)
    data = data.b
    len = data.bytesize
    head = [0x80 | op].pack("C") + (len < 126 ? [0x80 | len].pack("C") : len < 65536 ? [0x80 | 126, len].pack("Cn") : [0x80 | 127, len].pack("CQ>"))
    mask = "\x01\x02\x03\x04".b
    @io.write(head + mask + data.bytes.each_with_index.map { |b, i| b ^ (i % 4 + 1) }.pack("C*"))
  rescue Errno::EPIPE, Errno::ECONNRESET
    # gone already
  end

  def text(data) = frame(1, data.is_a?(String) ? data : data.to_json)
  def id(**params) = { channel: "ChatChannel", **params }.to_json
  def subscribe(**params) = text({ command: "subscribe", identifier: id(**params) })
  def unsubscribe(**params) = text({ command: "unsubscribe", identifier: id(**params) })
  def act(action, data = {}, **params) = text({ command: "message", identifier: id(**params), data: { action: action, **data }.to_json })
  def drop = @io.close
  def close = (@closing = true; frame(8, [1000].pack("n")))

  # [opcode, payload], or nil after `wait` seconds of nothing
  def read(wait)
    return nil unless @io.wait_readable(wait)
    b, l = (@io.read(2) or return [:eof]).bytes
    l &= 127
    case l
    when 126 then l = @io.read(2).unpack1("n")
    when 127 then l = @io.read(8).unpack1("Q>")
    end
    [b & 15, l == 0 ? "" : @io.read(l)]
  rescue Errno::ECONNRESET, Errno::EPIPE
    [:eof]
  end

  # what comes until there's been nothing for a while (heartbeats left out)
  def hear(wait = 0.4)
    while (m = read(wait))
      case m[0]
      when 1 then puts "  #{@name} <- #{m[1]}" unless m[1].include?('"type":"ping"')
      when 8
        puts "  #{@name} closed #{m[1].unpack1("n").inspect}"
        frame(8, m[1]) unless @closing # (a browser answers)
      when 10 then puts "  #{@name} pong #{m[1]}"
      when :eof then break puts("  #{@name} is off")
      end
    end
  end

  # the next heartbeat (every 3 s), its time left out
  def ping
    m = read(4) until m == [:eof] || m&.last&.include?("ping")
    puts "  #{@name} <- #{m.last.sub(Time.now.to_i.to_s[..-3], "TIME").sub(/TIME\d\d/, "TIME")}"
  end

  # n messages, as fast as they come
  def count(n)
    n.times { m = read(5) or return puts("  #{@name} lacks some") }
    puts "  #{@name} heard #{n}"
  end
end

def get(path) = Net::HTTP.get(URI("http://127.0.0.1:#{PORT}#{path}"))
def step(what) = puts("#{what}:")

step "opening"
a = Client.new("ann")
p a.status, a.headers["upgrade"].downcase, a.headers["sec-websocket-accept"], a.headers["sec-websocket-protocol"]
a.hear
b = Client.new("bob", protocols: nil)
p b.status, b.headers["sec-websocket-protocol"]
b.hear
step "refused"
p Client.new("eve", origin: "http://bad.test").status
Client.new("", "").hear
p get("/cable")
step "subscribing"
a.subscribe(room: 1); a.hear
b.subscribe(room: 1); b.hear
b.subscribe(watch: 1); b.hear
b.subscribe(room: 2, watch: 1); b.hear
step "a browser speaks"
a.act("speak", { text: "hello <b> é \u2028" }, room: 1); a.hear; b.hear
a.act("speak", { text: "again" }, room: 1); a.hear; b.hear
a.act("whisper", { text: "me" }, room: 1); a.hear; b.hear
step "a request speaks"
get("/say?1&hi"); a.hear; b.hear
get("/say?2&two"); a.hear; b.hear
get("/say?3&nobody"); a.hear; b.hear
get("/say?1&many&500"); a.count(500); b.count(500)
step "a big message, a ping"
a.act("whisper", { text: "x" * 70_000 }, room: 1)
m = a.read(2); p m[0], m[1].bytesize
a.frame(9, "beat"); a.hear
step "errors"
a.act("fail", {}, room: 1); a.act("nothing", {}, room: 1); a.text("not json"); a.act("speak", { text: "x" }, room: 9); a.hear
a.act("whisper", { text: "still here" }, room: 1); a.hear
step "a block's stream, timers"
c = Client.new("cat"); c.subscribe(channel: "TickChannel", room: 5, loud: 1); c.hear(0.6)
get("/say?5&psst"); c.hear
step "a heartbeat"
c.ping
step "leaving"
a.act("leave", {}, room: 1); get("/say?1&left"); a.hear; b.hear
b.unsubscribe(room: 1); b.hear
get("/say?1&nobody"); b.hear
a.drop; b.hear
step "closing"
c.act("bye", {}, channel: "TickChannel", room: 5, loud: 1); c.hear; b.hear
d = Client.new("dan"); d.hear
d.close; d.hear; b.hear
e = Client.new("fay"); e.hear
get("/kick?fay"); e.hear; b.hear
get("/restart"); b.hear
