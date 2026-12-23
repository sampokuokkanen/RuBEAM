# `a.b.c`, where some class's `c` changes its receiver: `a.b` is evaluated once
class Changer
  def t = (@n = (@n || 0) + 1)
  def label = (@l ||= "l")
end
class Post
  attr_accessor :name, :tags
  def initialize(name) = (@name = name; @tags = [])
  def t = "t"
  def label = "post"
end
class User
  attr_accessor :post
  def self.first = (puts("first"); new)
  def initialize = @post = Post.new("p")
  def changer = @changer ||= Changer.new
end

p User.first.post.t
p User.first.post.label
p User.first.post.name.size
p User.first.changer.t
x = User.first.post.t
p x
User.first.post.tags << 1
User.first.post.name << "x"
User.first.post.tags.push(1, 2)
User.first.post.name = "z"
User.first.post.name ||= "z"
User.first.post.name += "z"
User.first.post.tags[0] = 1
User.first.post.tags[0] ||= 1

queue = [User.new, User.new, User.new, User.new]
p queue.shift.post.t, queue.size
p queue.shift.post.label, queue.size
queue.shift.post.tags.each { |t| p t }
p queue.size

# what a call changes still goes back all the way
u = User.new
u.post.name << "!"
u.post.tags << 1
u.post.tags << 2
u.post.tags.push(3)
u.post.tags.each { |t| u.post.name << t.to_s }
p u.changer.t, u.changer.t, u.post.name, u.post.tags
