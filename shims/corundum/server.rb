# `require "corundum/server"`: an HTTP/1.1 server for Rack apps, on OTP.
#
#   Corundum::Server.run(app, Port: 9292, Host: "0.0.0.0")
#
# Connections are BEAM processes (Corundum::Native::Server: gen_tcp, an acceptor
# per scheduler, keep-alive). Values are immutable, so every request runs the
# app on its own copy of it: state an app keeps in instance variables between
# requests doesn't carry over. Constants and class-level state do.
require "stringio"

module Corundum
  module Server
    def self.run(app, **opts)
      host = opts[:Host] || opts[:host] || "0.0.0.0"
      port = (opts[:Port] || opts[:port] || 9292).to_i
      handler = ->(req) { Corundum::Server.handle(app, req, host, port) }
      __native__(:Server, :serve, host, port, handler,
                 { "max_requests" => opts[:max_requests], "quiet" => opts[:quiet] })
    end

    def self.env_for(req, host, port)
      env = {
        "REQUEST_METHOD" => req["method"],
        "SCRIPT_NAME" => "",
        "PATH_INFO" => req["path"],
        "QUERY_STRING" => req["query"],
        "SERVER_NAME" => host,
        "SERVER_PORT" => port.to_s,
        "SERVER_PROTOCOL" => req["version"],
        "REMOTE_ADDR" => req["remote_addr"],
        "rack.url_scheme" => "http",
        "rack.input" => StringIO.new(req["body"]),
        "rack.errors" => $stderr,
        "rack.multithread" => true,
        "rack.multiprocess" => false,
        "rack.run_once" => false,
        "rack.hijack?" => false
      }
      req["headers"].each do |name, value|
        key = name.upcase.tr("-", "_")
        if key == "CONTENT_TYPE" || key == "CONTENT_LENGTH"
          env[key] = value
        else
          key = "HTTP_#{key}"
          sep = key == "HTTP_COOKIE" ? "; " : ", "
          env[key] = env.key?(key) ? "#{env[key]}#{sep}#{value}" : value
        end
      end
      if (h = env["HTTP_HOST"])
        name, p = h.split(":", 2)
        env["SERVER_NAME"] = name
        env["SERVER_PORT"] = p if p
      end
      env
    end

    def self.handle(app, req, host, port)
      status, headers, body = app.call(env_for(req, host, port))
      out = []
      headers.each do |k, v|
        if v.is_a?(Array)
          v.each { |x| out << [k.to_s, x.to_s] }
        else
          v.to_s.split("\n").each { |x| out << [k.to_s, x] }
        end
      end
      [status.to_i, out, body_string(body)]
    end

    def self.body_string(body)
      parts = []
      if body.respond_to?(:to_ary)
        body.to_ary.each { |s| parts << s.to_s }
      elsif body.respond_to?(:each)
        body.each { |s| parts << s.to_s }
      end
      body.close if body.respond_to?(:close)
      parts.join
    end
  end
end

# rackup's handler interface (`Rackup::Handler::Corundum.run(app, **options)`)
module Rackup
  module Handler
    module Corundum
      def self.run(app, **options)
        ::Corundum::Server.run(app, **options)
      end
    end
  end
end
