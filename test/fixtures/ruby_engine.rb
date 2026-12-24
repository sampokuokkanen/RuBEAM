# `if RUBY_ENGINE == "…"`: one branch is compiled, in place of the whole. (CRuby
# takes the other branches, which say the same.)
if RUBY_ENGINE == "corundum"
  class Tag
    def name = "tag"
  end
else
  class Tag
    def name = ["t", "ag"].join
  end
end

class Post
  if RUBY_ENGINE != "ruby"
    def title = "a title"
  elsif RUBY_ENGINE == "ruby"
    def title = "a title".dup
  end

  unless RUBY_ENGINE == "corundum"
    def self.only = eval("1")
  else
    def self.only = 1
  end
end

p Tag.new.name, Post.new.title, Post.only
x = 1 if RUBY_ENGINE == "neither"
p x
y = if RUBY_ENGINE == "neither" then 1 else 2 end
p y, (RUBY_ENGINE == "neither" ? 1 : 2)
def last
  puts "in last"
  3 if RUBY_ENGINE == "neither"
end
p last
def skipped
  return 4 unless RUBY_ENGINE == "neither"
  5
end
p skipped, [1, 2].map { |i| i * 2 unless RUBY_ENGINE == "neither" }
