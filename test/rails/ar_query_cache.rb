# The query cache: a query asked again in the same request (the executor turns
# the cache on) is answered from it, until something is written.
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:posts) { |t| t.string :title; t.integer :likes, default: 0 }
  create_table(:comments) { |t| t.integer :post_id; t.string :body }
end
class Post < ActiveRecord::Base
  has_many :comments
end
class Comment < ActiveRecord::Base
  belongs_to :post
end
3.times { |i| Comment.create!(post_id: Post.create!(title: "p#{i}").id, body: "c#{i}") }

# [ran, answered from the cache], leaving out what isn't a SELECT
SEEN = Queue.new
ActiveSupport::Notifications.subscribe("sql.active_record") do |_, _, _, _, payload|
  SEEN << (payload[:cached] ? :cached : :ran) if payload[:sql].start_with?("SELECT") && payload[:name] != "SCHEMA"
end
def seen
  out = []
  out << SEEN.pop until SEEN.empty?
  [out.count(:ran), out.count(:cached)]
end
def show(what, value) = puts("#{what}: #{value.inspect} #{seen}")

show "off", 2.times.map { Post.where(id: 2).load.map(&:title) }

ActiveRecord::Base.cache do
  show "no value", 2.times.map { Post.order(:id).load.map(&:title) }
  show "where", 3.times.map { Post.where(id: 2).load.map(&:title) }
  show "another value", Post.where(id: 3).load.map(&:title)
  show "find", 2.times.map { Post.find(1).title }
  show "find_by", 2.times.map { Post.find_by(title: "p1").id }
  show "to_a", 2.times.map { Post.where(title: "p2").to_a.map(&:id) }
  show "count", 2.times.map { Post.where(likes: 0).count }
  show "pluck", 2.times.map { Post.where(id: [1, 2]).pluck(:title) }
  show "belongs_to", 2.times.map { Comment.find(2).post.title }
  show "has_many", 2.times.map { Post.find(3).comments.map(&:body) }
  show "none", 2.times.map { Post.find_by(id: 99) }

  Post.find(1).update!(title: "new")
  seen
  show "written", 2.times.map { Post.find(1).title }
  show "written, where", 2.times.map { Post.where(id: 1).load.map(&:title) }
  Post.create!(title: "p3")
  seen
  show "created", 2.times.map { Post.where(likes: 0).count }
  Post.where(id: 4).delete_all
  show "deleted", 2.times.map { Post.where(likes: 0).count }

  Post.transaction do
    Post.where(id: 2).update_all(title: "undone")
    show "in a transaction", 2.times.map { Post.find(2).title }
    raise ActiveRecord::Rollback
  end
  show "rolled back", 2.times.map { Post.find(2).title }
  Post.connection.execute("UPDATE posts SET title = 'raw' WHERE id = 3")
  show "by SQL", 2.times.map { Post.find(3).title }
  Post.insert_all([{ title: "all" }])
  show "insert_all", 2.times.map { Post.where(likes: 0).count }

  show "uncached", Post.uncached { 2.times.map { Post.find(1).title } }
  show "cached again", 2.times.map { Post.find(1).title }
  show "locked", 2.times.map { Post.lock.find(1).title }

  a = Post.where(id: 2).load.first
  a.title = "mine"
  show "each has its own", [a.title, Post.where(id: 2).load.first.title]
end
show "off again", 2.times.map { Post.where(id: 2).load.map(&:title) }

# what a request does
class AppExecutor < ActiveSupport::Executor; end
ActiveRecord::QueryCache.install_executor_hooks(AppExecutor)
2.times do |i|
  AppExecutor.wrap { show "request #{i}", 2.times.map { Post.where(id: 2).load.map(&:title) } }
end
show "after", 2.times.map { Post.where(id: 2).load.map(&:title) }
