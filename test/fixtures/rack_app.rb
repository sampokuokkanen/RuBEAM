require "rack"

class Hello
  def call(env)
    req = Rack::Request.new(env)
    case req.path_info
    when "/"
      [200, { "content-type" => "text/plain" }, ["hello #{req.params["name"] || "world"}"]]
    when "/json"
      res = Rack::Response.new
      res.set_header("content-type", "application/json")
      res.set_cookie("seen", { value: "1", path: "/" })
      res.write(%({"method":"#{req.request_method}","q":#{req.GET.to_a.inspect.dump}}))
      res.finish
    when "/form"
      [200, { "content-type" => "text/plain" }, [req.POST.sort.map { |k, v| "#{k}=#{v}" }.join("&")]]
    else
      [404, { "content-type" => "text/plain" }, ["not found: #{req.path_info}"]]
    end
  end
end

class Shout
  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    parts = []
    body.each { |s| parts << s.upcase }
    [status, headers.merge("x-shout" => "yes"), parts]
  end
end

app = Rack::Builder.new do
  use Rack::ContentLength
  map "/loud" do
    use Shout
    run Hello.new
  end
  run Hello.new
end.to_app

mock = Rack::MockRequest.new(app)
[["/", {}], ["/?name=rack", {}], ["/loud/?name=x", {}], ["/json?a=1&b[]=2&b[]=3", {}], ["/missing", {}]].each do |path, opts|
  r = mock.get(path, opts)
  puts "#{path} -> #{r.status} #{r.headers.sort.to_h} #{r.body}"
end
r = mock.post("/form", input: "x=1&y=hello+there&z=%E2%9C%93", "CONTENT_TYPE" => "application/x-www-form-urlencoded")
puts "/form -> #{r.status} #{r.body} #{r["content-length"]}"
p Rack::Utils.parse_nested_query("a[b][c]=1&a[d][]=2&a[d][]=3&e"), Rack::Utils.build_query("x" => "1 2", "y" => ["a", "b"])
p Rack::Utils.escape_html(%(<a href="x">&'</a>)), Rack::Utils.status_code(:not_found)
