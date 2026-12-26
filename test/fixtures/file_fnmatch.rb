# File.fnmatch, and a thread that fails (it says so on stderr)
P = File::FNM_PATHNAME
D = File::FNM_DOTMATCH
[
  ["cat", "cat"], ["cat", "category"], ["c{at,ub}s", "cats"], ["c{at,ub}s", "cats", File::FNM_EXTGLOB], ["{a,b{c,d}}x", "bdx", File::FNM_EXTGLOB],
  ["c?t", "cat"], ["c??t", "cat"], ["c*", "cats"], ["c/**/t", "c/a/b/t"], ["c/**/t", "c/a/b/t", P], ["ca[a-z]", "cat"], ["ca[^t]", "cat"], ["ca[!t]", "cab"],
  ["cat", "CAT"], ["cat", "CAT", File::FNM_CASEFOLD], ["?", "/", P], ["*", "/", P], ["*", "a/b"], ["*", "a/b", P], ["[/]", "/", P],
  ["\\?", "?"], ["\\a", "a"], ["\\a", "\\a", File::FNM_NOESCAPE], ["[\\?]", "?"], ["*", ".profile"], ["*", ".profile", D], [".*", ".profile"],
  ["*/*", "dave/.profile"], ["*/*", "dave/.profile", P], ["*/*", "dave/.profile", P | D],
  ["**/*.rb", "main.rb"], ["**/*.rb", "./main.rb"], ["**/*.rb", "lib/song.rb"], ["**.rb", "main.rb"], ["**.rb", "./main.rb"], ["**.rb", "lib/song.rb"], ["*", "dave/.profile"],
  ["**/foo", "a/b/c/foo", P], ["**/foo", "/a/b/c/foo", P], ["**/foo", "a/.b/c/foo", P], ["**/foo", "a/.b/c/foo", P | D], ["**/*", "c/.d", P],
  ["t:*", "t:t1"], ["[]a]", "]"], ["[a", "[a"], ["a**b", "axxb"], ["é?", "éà"], ["", ""], ["*", ""], ["[a-]", "-"], ["a/", "a/", P], ["*.{rb,ru}", "x.ru", 16]
].each { |a| puts "#{a.inspect} #{File.fnmatch(*a)} #{File.fnmatch?(*a)}" }

t = Thread.new do
  Thread.current.report_on_exception = false
  raise ArgumentError, "lost"
end
sleep 0.1
p t.status, Thread.report_on_exception
begin
  t.value
rescue => e
  p e
end
