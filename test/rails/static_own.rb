# ActionDispatch::FileHandler with methods of the program's own, as a gem may put in front (see static_files.rb)
require "action_controller"
require "action_dispatch"
require "tmpdir"
require "fileutils"

ROOT = Dir.mktmpdir
ActionDispatch::Static # (FileHandler is in its file)
File.write("#{ROOT}/real.html", "a file")
module Renamed
  private
    def clean_path(path) = path == "/other" ? super("/real") : super
end
ActionDispatch::FileHandler.prepend(Renamed)
class Shouted < ActionDispatch::FileHandler
  private
    def find_file(path, env) = super(path.downcase, env)
end
def ask(handler, path, method = "GET") = handler.attempt({ "REQUEST_METHOD" => method, "PATH_INFO" => path, "SCRIPT_NAME" => "" })&.first
handler = ActionDispatch::FileHandler.new(ROOT)
p ask(handler, "/real"), ask(handler, "/other"), ask(handler, "/none"), ask(handler, "/other", "HEAD"), ask(handler, "/other", "POST")
shouted = Shouted.new(ROOT)
p ask(shouted, "/REAL"), ask(shouted, "/OTHER"), ask(shouted, "/NONE")
FileUtils.rm_rf(ROOT)
