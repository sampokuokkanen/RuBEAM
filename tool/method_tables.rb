# The core classes' method names, for lib/rubeam/method_tables.ex: rewrites its lists
# from the Ruby that runs this.
#   ruby tool/method_tables.rb
FILE = File.join(__dir__, "../lib/rubeam/method_tables.ex")
names = {}
[Enumerable, Array, Hash, String, Integer, Float, Symbol, Range, NilClass, TrueClass, FalseClass, Proc, Regexp, MatchData, Encoding, Method, Enumerator].each do |c|
  names[c.name.downcase] = c.instance_methods.sort
end
src = File.read(FILE)
src.gsub!(/^  @(\w+) MapSet\.new\(~w\((.*?)\)\)$/) { names[$1] ? "  @#{$1} MapSet.new(~w(#{names[$1].join(" ")}))" : $& }
src.sub!(/Generated from CRuby [\d.]+ \(.*?\)/, "Generated from CRuby #{RUBY_VERSION} (`tool/method_tables.rb`)")
File.write(FILE, src)
