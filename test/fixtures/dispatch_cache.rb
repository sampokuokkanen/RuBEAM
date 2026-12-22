# Calls to methods defined at run time are cached per process (by class and
# name) only as long as no method is defined or removed since.
class Post
  def initialize = (@votes = 3)
  def to_s = "post"
end

def ask(post)
  [post.respond_to?(:votes), (post.votes rescue "no votes"), (post.extra rescue "no extra")]
end

post = Post.new
p ask(post)
Post.class_eval("def votes; @votes; end")
p ask(post)
Post.define_method(:extra) { "extra #{votes}" }
p ask(post)
Post.class_eval("def votes; @votes * 10; end")
p ask(post)
Post.send(:remove_method, :extra)
p ask(post)
p Thread.new { ask(Post.new) }.value
