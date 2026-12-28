require "rubeam/server"

# The env a request makes, and the ways an app may give its headers and body.
class App
  class Body
    def initialize(parts, fail: false) = (@parts, @fail = parts, fail)

    def each
      @parts.each { |x| yield x }
      raise "broken body" if @fail
    end

    def close = $stdout.puts("closed")
  end

  class Headers < Hash; end
  # as ActiveSupport::SafeBuffer
  class Safe < String
    def to_s = self
  end

  class Shown
    def to_s = "shown"
  end

  def call(env)
    case env["PATH_INFO"]
    when "/env"
      env["added"] = 1
      keys = env.keys.reject { |k| k.start_with?("rack.") }
      [200, { "content-type" => "text/plain" }, keys.map { |k| "#{k}=#{env[k]}\n" }]
    when "/headers"
      h = Headers.new
      h["X-Empty"] = ""
      h["x-lines"] = "a\nb"
      h["x-list"] = ["1", 2]
      h["x-nil"] = nil
      h[:"x-sym"] = 3
      h["x-safe"] = Safe.new("safe")
      h["x-own"] = Shown.new
      [200, h, ["ok"]]
    when "/pairs" then ["202", [["x-a", "1"], ["x-a", "2"]], Body.new(["é", "b"])]
    when "/safe" then [200, {}, [Safe.new("<b>")]]
    when "/own" then [200, {}, [Shown.new]]
    when "/none" then [204, {}, []]
    when "/broken" then [200, {}, Body.new(["x"], fail: true)]
    end
  end
end

RuBEAM::Server.run(App.new, Port: ENV["PORT"].to_i, Host: "127.0.0.1", max_requests: 11, quiet: true)
