# ActionDispatch::Static: what is served from public/, and what goes on to the application
require "action_controller"
require "action_dispatch"
require "tmpdir"
require "fileutils"
require "logger"

ROOT = Dir.mktmpdir
def put(name, text = name)
  FileUtils.mkdir_p(File.dirname("#{ROOT}/#{name}"))
  File.write("#{ROOT}/#{name}", text)
end
put("about.html")
put("robots.txt")
put("plain")
put("zipped.gz")
put("page.html.br")
put("docs/index.html")
put("docs/guide.html")
put("docs/deep/file.css")
put("with space.html")

SERVED = ActionDispatch::Static.new(->(env) { [404, {}, ["the app: #{env["PATH_INFO"]}"]] }, ROOT)
def ask(path, app: SERVED, **env)
  status, headers, body = app.call({ "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "" }.merge(env.transform_keys(&:to_s)))
  text = +""
  body.each { |part| text << part }
  body.close if body.respond_to?(:close)
  puts "#{path.inspect} #{status} #{headers["content-type"].inspect} #{headers["content-encoding"].inspect} #{text}"
end

paths = %w[/ /about /about.html /about/ /About2 /robots /robots.txt /plain /plain/x /zipped /page /docs /docs/ /docs/guide /docs/none
  /docs/deep/file.css /docs/deep/file /none /none/at/all /none.html //about /docs//guide /../about /with%20space /a-b_c1 /none/]
paths.each { |path| ask(path) }
ask("/page", HTTP_ACCEPT_ENCODING: "br")
ask("/zipped", HTTP_ACCEPT_ENCODING: "gzip")
ask("/about", REQUEST_METHOD: "POST")
ask("/about", REQUEST_METHOD: "HEAD")
ask("")

# one that comes, and one that goes
ask("/late")
put("late.html")
ask("/late")
File.delete("#{ROOT}/late.html")
ask("/late")

ask("/later")
system("cp", "#{ROOT}/about.html", "#{ROOT}/later.html")
ask("/later")
ask("/last")
File.open("#{ROOT}/last.html", "w") { |f| f << "opened" }
ask("/last")
ask("/moved")
File.rename("#{ROOT}/last.html", "#{ROOT}/moved.html")
ask("/moved")
ask("/last")
ask("/log")
Logger.new("#{ROOT}/log").info("made by a logger")
p SERVED.call({ "REQUEST_METHOD" => "GET", "PATH_INFO" => "/log" })[0]

# without the compressed ones, with another index, headers of its own
other = ActionDispatch::Static.new(->(env) { [404, {}, ["the app"]] }, ROOT, index: "guide", headers: { "x-from" => "files" })
ask("/docs", app: other)
ask("/none", app: other)
handler = ActionDispatch::FileHandler.new(ROOT, precompressed: [], compressible_content_types: /nothing/)
p handler.attempt({ "REQUEST_METHOD" => "GET", "PATH_INFO" => "/zipped" }), handler.attempt({ "REQUEST_METHOD" => "GET", "PATH_INFO" => "/none" })
p handler.attempt({ "REQUEST_METHOD" => "GET", "PATH_INFO" => "/about" })&.first
FileUtils.rm_rf(ROOT)
