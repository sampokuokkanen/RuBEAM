# Rack::Request and ActionDispatch::Request behind a proxy: the scheme, host and port from each of its headers, and without them
require "rack"
require "action_dispatch"

BASE = { "REQUEST_METHOD" => "GET", "PATH_INFO" => "/x", "QUERY_STRING" => "", "SCRIPT_NAME" => "", "SERVER_NAME" => "inner", "SERVER_PORT" => "8080",
  "rack.url_scheme" => "http", "REMOTE_ADDR" => "127.0.0.1", "HTTP_HOST" => "inner:8080" }
HEADERS = [
  {}, { "HTTPS" => "on" }, { "HTTP_X_FORWARDED_SSL" => "on" }, { "HTTP_X_FORWARDED_PROTO" => "https" }, { "HTTP_X_FORWARDED_PROTO" => "https, http" },
  { "HTTP_X_FORWARDED_PROTO" => "gopher" }, { "HTTP_X_FORWARDED_PROTO" => "" }, { "HTTP_X_FORWARDED_SCHEME" => "wss" },
  { "HTTP_X_FORWARDED_SCHEME" => "https", "HTTP_X_FORWARDED_PROTO" => "http" }, { "HTTP_X_FORWARDED_HOST" => "a.example, b.example:81" },
  { "HTTP_X_FORWARDED_HOST" => "" }, { "HTTP_X_FORWARDED_PORT" => "444" }, { "HTTP_X_FORWARDED_PORT" => "x, 445" }, { "HTTP_X_FORWARDED_FOR" => "1.2.3.4, 10.0.0.1" },
  { "HTTP_X_FORWARDED_FOR" => "[::1]:80" }, { "HTTP_FORWARDED" => "for=1.1.1.1:99;host=f.example;proto=https" },
  { "HTTP_FORWARDED" => "proto=https", "HTTP_X_FORWARDED_PROTO" => "http" }, { "HTTP_FORWARDED" => "nothing" }, { "HTTP_FORWARDED" => "" }
]
def asked(request)
  [request.scheme, request.ssl?, request.host, request.port, request.host_with_port, request.base_url, request.ip,
    request.forwarded_for, request.forwarded_port, request.forwarded_authority]
rescue => e
  e.class
end
HEADERS.each do |more|
  puts more.inspect
  p asked(Rack::Request.new(BASE.merge(more)))
  r = ActionDispatch::Request.new(BASE.merge(more))
  p [r.scheme, r.ssl?, r.host, r.port, r.protocol, r.url, r.remote_ip] rescue p $!.class
end
Rack::Request.forwarded_priority = [:x_forwarded]
p asked(Rack::Request.new(BASE.merge("HTTP_FORWARDED" => "host=f.example;proto=https"))), asked(Rack::Request.new(BASE))
Rack::Request.forwarded_priority = [:x_forwarded, :forwarded]
Rack::Request.x_forwarded_proto_priority = [:scheme, :proto]
p asked(Rack::Request.new(BASE.merge("HTTP_FORWARDED" => "host=f.example;proto=https", "HTTP_X_FORWARDED_HOST" => "x.example", "HTTP_X_FORWARDED_SCHEME" => "https", "HTTP_X_FORWARDED_PROTO" => "http")))
p Rack::Request.new(BASE).respond_to?(:forwarded_scheme), Rack::Request.new(BASE).respond_to?(:forwarded_port)

puts "== a proxy's header of the program's own"
class ActionDispatch::Request
  private
    def get_http_forwarded(token) = (token == :proto && get_header("HTTP_X_EDGE_PROTO")&.then { |proto| [proto] }) || super
end
class Behind < Rack::Request
  private
    def get_http_forwarded(token) = { proto: ["https"], host: ["front.example"], for: ["9.9.9.9:444"] }[token]
end
p asked(Behind.new(BASE))
request = ActionDispatch::Request.new(BASE.merge("HTTP_X_EDGE_PROTO" => "https"))
p request.ssl?, request.scheme, request.url, ActionDispatch::Request.new(BASE).ssl?
