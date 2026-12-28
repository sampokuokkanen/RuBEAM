# ActionController::Live: response.stream and send_stream, errors before and after
# the first piece, and a file handed to the web server (Rack::Sendfile)
require "action_controller"
require "logger"
require "tempfile"

class StreamsController < ActionController::Base
  include ActionController::Live

  def pieces
    response.headers["Content-Type"] = "text/plain"
    3.times { |i| response.stream.write "piece #{i}\n" }
    response.stream.writeln "last"
  ensure
    response.stream.close
  end

  def download
    cookies[:seen] = "yes"
    send_stream(filename: "list é.csv", type: "text/csv") do |stream|
      stream.write "a,b\n"
      stream.write "1,2\n"
    end
  end

  def kept
    expires_in 1.hour, public: true
    send_stream(filename: "x.txt", disposition: "inline") { |s| s.write "text" }
  end

  def plain = render(plain: "as ever")

  def early = raise(ArgumentError, "nothing sent yet")

  def late
    response.stream.write "start;"
    raise ArgumentError, "after the start"
  ensure
    response.stream.close
  end

  def after_close
    response.stream.write "x"
    response.stream.close
    response.stream.write "y"
  rescue IOError => e
    logger.info e.message
  end
end

ActionController::Base.logger = Logger.new($stdout, formatter: ->(_, _, _, m) { m.to_s.lines.grep(/Error \(|closed stream/).map { |l| "log: #{l.strip}\n" }.uniq.join })

def show(action)
  env = Rack::MockRequest.env_for("/streams/#{action}", "SERVER_PROTOCOL" => "HTTP/1.1")
  status, headers, body = StreamsController.action(action).call(env)
  parts = +""
  body.each { |s| parts << s }
  body.close
  p [action, status, parts]
  p headers.to_h.slice("content-type", "content-disposition", "cache-control", "etag", "content-length").sort
rescue => e
  puts "#{action}: #{e.class}: #{e.message}"
end

%i[pieces download kept plain early late after_close].each { |a| show(a) }

# the server sends the file: closing its body changes a copy
class FileApp
  def initialize(path) = @path = path
  def call(env)
    _, headers, body = Rack::Files.new(nil).serving(Rack::Request.new(env), @path)
    [200, headers, Rack::BodyProxy.new(body) { puts "closed" }]
  end
end
file = Tempfile.new("sent")
file.write("in the file")
file.close
env = Rack::MockRequest.env_for("/")
status, headers, body = Rack::Sendfile.new(FileApp.new(file.path), "X-Sendfile").call(env)
p status, headers["x-sendfile"] == File.expand_path(file.path), headers["content-length"]
body.each { |s| p s }
body.close
