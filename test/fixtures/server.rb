require "corundum/server"

class App
  def call(env)
    input = env["rack.input"].read
    body = "#{env["REQUEST_METHOD"]} #{env["PATH_INFO"]} q=#{env["QUERY_STRING"]} host=#{env["SERVER_NAME"]} " \
           "type=#{env["CONTENT_TYPE"]} ua=#{env["HTTP_USER_AGENT"]} in=#{input}"
    [201, { "content-type" => "text/plain", "set-cookie" => ["a=1", "b=2"] }, [body]]
  end
end

Corundum::Server.run(App.new, Port: ENV["PORT"].to_i, Host: "127.0.0.1", max_requests: 3, quiet: true)
puts "served"
