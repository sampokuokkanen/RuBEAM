# ActionDispatch::Static in a program without Action Controller
require "action_dispatch"
require "tmpdir"
ROOT = Dir.mktmpdir
File.write("#{ROOT}/robots.txt", "r")
APP = ActionDispatch::Static.new(->(env) { [404, {}, ["app"]] }, ROOT)
def ask(path, method = "GET")
  status, headers, body = APP.call({ "REQUEST_METHOD" => method, "PATH_INFO" => path, "SCRIPT_NAME" => "" })
  text = +""
  body.each { |x| text << x }
  p [path, status, headers["content-type"], text]
end
ask("/robots.txt")
ask("/none.css")
ask("/x", "POST")
