# A lexer whose own load_lexer names a file that isn't there
def load_lexer(name) = raise(LoadError, "no #{name}")
begin
  require_relative "rouge/lexers/outer"
  puts "there"
rescue LoadError
  puts "fallback"
end
