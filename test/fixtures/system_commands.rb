# system, backticks, $? and Process's ids (what a command prints goes to a file here: the tests don't see its output)
require "tmpdir"
Dir.mktmpdir do |d|
  f = File.join(d, "o ut.txt")
  p system("echo to file; echo err >&2", out: f, err: [:child, :out]), File.read(f), $?.class
  p system("echo more", out: [f, "a"]), File.read(f).lines.size
  p system("echo", "a b", "$HOME", out: f), File.read(f)
  p system({"FOO" => "bar"}, "echo $FOO", out: f), File.read(f)
  p system("pwd", chdir: "/", out: f), File.read(f)
  p system("cat", in: f, out: File::NULL)
end
p $?.success?, $?.exitstatus, $? == 0, $?.to_s.sub(/\d+/, "N"), $?.inspect.sub(/\d+/, "N")
p system("exit 3"), $?.exitstatus, $?.success?, $?.to_i
p system("no_such_cmd_x"), $?.exitstatus
p `echo out`, $?.exitstatus, %x(exit 2), $?.exitstatus, $?.pid.is_a?(Integer), Process.last_status == $?
t = Thread.new { system("exit 7"); $?.exitstatus }
system("true")
p t.value, $?.exitstatus
begin; system("exit 4", exception: true); rescue RuntimeError => e; puts e.message; end
begin; system("no_such_cmd_x", exception: true); rescue Errno::ENOENT => e; puts e.message; end
begin; `no_such_cmd_x`; rescue Errno::ENOENT => e; puts e.message; end
class Own
  def system(x) = "own #{x}"
  def go = [system("a"), send(:system, "b")]
end
p Own.new.go, Kernel.system("exit 1")
p Process.uid == Process.euid, Process.gid.is_a?(Integer), Process.uid == `id -u`.to_i
