# `require "rubeam/server"`: an HTTP/1.1 server for Rack apps, on OTP.
#
#   RuBEAM::Server.run(app, Port: 9292, Host: "0.0.0.0")
#
# Connections are BEAM processes (RuBEAM::Native::Server: gen_tcp, an acceptor
# per scheduler, keep-alive). Values are immutable, so every request runs the
# app on its own copy of it: state an app keeps in instance variables between
# requests doesn't carry over. Constants and class-level state do.
require "stringio"

module RuBEAM
  module Server
    def self.run(app, **opts)
      host = opts[:Host] || opts[:host] || "0.0.0.0"
      port = (opts[:Port] || opts[:port] || 9292).to_i
      handler = ->(env, input) { RuBEAM::Server.handle(app, env, input) }
      __native__(:Server, :serve, host, port, handler,
                 { "max_requests" => opts[:max_requests], "quiet" => opts[:quiet], "to_s" => ->(v) { v.to_s } })
    end

    # One request: `env` is the Rack env, but for what's made here, and `input` the
    # request's body. The status, the headers as the app gave them and the body as a
    # string go back (RuBEAM::Native::Server makes both ends).
    def self.handle(app, env, input)
      env["rack.input"] = StringIO.new(input)
      env["rack.errors"] = $stderr
      status, headers, body = app.call(env)
      unless headers.is_a?(Hash) || headers.is_a?(Array)
        pairs = []
        headers.each { |k, v| pairs << [k, v] }
        headers = pairs
      end
      [status.to_i, headers, body_string(body)]
    end

    def self.body_string(body)
      if body.respond_to?(:to_ary)
        parts = body.to_ary
      else
        parts = []
        body.each { |s| parts << s } if body.respond_to?(:each)
      end
      parts.size == 1 ? parts[0].to_s : parts.join
    ensure
      body.close if body.respond_to?(:close)
    end
  end
end

# rackup's handler interface (`Rackup::Handler::RuBEAM.run(app, **options)`)
module Rackup
  module Handler
    module RuBEAM
      def self.run(app, **options)
        ::RuBEAM::Server.run(app, **options)
      end
    end
  end
end
