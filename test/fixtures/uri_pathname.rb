require "uri"
require "pathname"
u = URI.parse("sqlite3::memory:?pool=5")
p [u.scheme, u.opaque, u.path, u.query, u.to_s]
u = URI.parse("sqlite3:db/x.sqlite3")
p [u.opaque, u.path]
u = URI.parse("http://a.b/c?d")
p [u.opaque, u.path, u.query, u.to_s]
p Pathname.new("/a/b/../c/./d").cleanpath, Pathname.new("/a/b/c").relative_path_from(Pathname.new("/a/x"))
p Pathname.new("x.rb").sub_ext(".erb"), Pathname.new("a/b").parent.cleanpath
p File.join(Pathname.new("/a"), "b"), File.dirname(Pathname.new("/a/b/c"))
p Pathname.new(__FILE__).exist?, Pathname.new("/nonexistent/x").exist?, Pathname.new(__dir__).directory?
