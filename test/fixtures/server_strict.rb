require "corundum/server"

# before the server starts: allowed
String.define_method(:early) { "early" }

class App
  def call(env)
    body =
      begin
        String.define_method(:late) { "late" }
        "defined"
      rescue RuntimeError => e
        e.message
      end
    [200, { "content-type" => "text/plain" }, ["#{"x".respond_to?(:early)} #{"x".respond_to?(:late)} #{body}"]]
  end
end

Corundum::Server.run(App.new, Port: ENV["PORT"].to_i, Host: "127.0.0.1", max_requests: 1, quiet: true)
String.define_method(:after) { "after" }
p "x".respond_to?(:after)
