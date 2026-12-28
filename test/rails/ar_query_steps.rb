# What a query's short way must leave as it was: a connection given back and
# taken again, the events and their payload, names after a schema change, and
# the values find is given.
require "active_record"
require "tmpdir"

DIR = Dir.mktmpdir
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: "#{DIR}/a.sqlite3")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:posts) { |t| t.string :title; t.integer :rank }
end
class Post < ActiveRecord::Base; end
3.times { |i| Post.create!(title: "p#{i}", rank: i) }

def attempt
  yield
rescue => e
  "#{e.class}: #{e.message.lines.first.strip.chomp(":")}"
end

puts "== find"
p Post.find(2).title, Post.find("2").title, Post.find("2-slug").title, Post.find([1, 3]).map(&:id), Post.find([2]).map(&:id)
p attempt { Post.find(99) }, attempt { Post.find(nil) }, attempt { Post.find(2**70) }, attempt { Post.find(-(2**63) - 1) }
p Post.find_by(title: "p1")&.id, Post.find_by(title: :p1)&.id, Post.find_by(rank: "1")&.id, Post.find_by(rank: 1.0)&.id, Post.find_by(title: nil)
p Post.find_by(rank: 2**70), Post.find_by(title: 5), Post.find_by(id: true)&.id, Post.find_by(title: "p1", rank: 1)&.id

puts "== events"
seen = ->(name, _s, _f, _id, pl) do
  if name == "sql.active_record"
    puts "sql #{pl[:name].inspect} #{pl[:sql]} #{pl[:binds].map(&:value).inspect} #{pl[:type_casted_binds].inspect} rows=#{pl[:row_count].inspect} #{pl[:exception]&.first.inspect} #{pl[:exception_object]&.class.inspect}"
  else
    puts "instantiation #{pl.inspect}"
  end
end
ActiveSupport::Notifications.subscribed(seen, /\A(sql|instantiation)\.active_record\z/) do
  Post.find(1)
  Post.find_by(title: "p2")
  Post.find_by_sql("SELECT * FROM posts WHERE id > 1")
  Post.connection_pool.with_connection { |c| c.select_rows("SELECT title FROM posts WHERE id = 1") }
  p attempt { Post.find_by_sql("SELECT nope FROM posts") }
  p attempt { Post.find_by_sql("SELECT * FROM posts") { |r| raise "in the block" if r.id == 2 } }
  p Post.find(3).title
end

puts "== names after a schema change"
all = "SELECT * FROM posts WHERE id = 1"
Post.with_connection do |c|
  p c.select_all(all).columns, c.select_all(all).to_a
  c.execute("ALTER TABLE posts ADD COLUMN extra text DEFAULT 'x'")
  p c.select_all(all).columns, c.select_all(all).to_a
  c.execute("ALTER TABLE posts RENAME COLUMN extra TO other")
  p c.select_all(all).columns
  a = c.select_all("SELECT id, id FROM posts WHERE id < 3")
  b = c.select_all("SELECT id, id FROM posts WHERE id = 3")
  p a.rows, b.rows, a.length, b.length, a.to_a
end

puts "== given back, taken again"
Thread.new do
  pool = Post.connection_pool
  Post.find(1)
  p pool.active_connection?.nil?
  same = pool.with_connection { |c| pool.with_connection { |d| c.equal?(d) } }
  p same
  c = pool.lease_connection
  p pool.active_connection?.nil?, !!c.in_use?
  Post.find(1)
  p pool.active_connection?.nil?
  pool.release_connection
  p pool.active_connection?.nil?
  # (a connection used directly isn't clean: as Rails, it's checked again)
  Post.with_connection { |x| x.raw_connection.execute("SELECT 1") }
  p Post.find(2).title
  begin
    Post.transaction { Post.create!(title: "gone"); raise "back" }
  rescue => e
    p e.message
  end
  p Post.count, Post.with_connection { |x| x.open_transactions }
  pool.disconnect!
  p Post.find(3).title
end.join
p 5.times.map { Thread.new { [Post.find(1).title, Post.with_connection { |c| !!c.in_use? }] }.value }.uniq

puts "== without notifications"
class Quiet < ActiveRecord::Base
  self.abstract_class = true
  establish_connection(adapter: "sqlite3", database: "#{DIR}/a.sqlite3", sql_notifications: false)
end
class QuietPost < Quiet
  self.table_name = "posts"
end
ActiveSupport::Notifications.subscribed(->(*a) { puts a[0] }, /sql\.active_record/) do
  p QuietPost.find(1).title, QuietPost.count, QuietPost.where(rank: 1).first.title, QuietPost.find_by_sql("SELECT * FROM posts WHERE id = 2").size
  q = QuietPost.create!(title: "quiet")
  q.update!(title: "still")
  p QuietPost.find(q.id).title
  q.destroy
  p QuietPost.exists?(q.id)
end

puts "== callbacks"
class ActiveRecord::ConnectionAdapters::AbstractAdapter
  set_callback(:checkout, :after) { puts "checkout" }
  set_callback(:checkin, :before) { puts "checkin" }
end
Thread.new { Post.find(1); Post.find(2) }.join
