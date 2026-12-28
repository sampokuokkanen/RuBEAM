# What a query asks of its model is kept until a setting changes: here each
# changes after queries that used it.
require "active_record"
require "tmpdir"

DIR = Dir.mktmpdir
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: "#{DIR}/a.sqlite3")
ActiveRecord::Schema.verbose = false
def tables(tag)
  ActiveRecord::Schema.define do
    create_table(:posts) { |t| t.string :title; t.string :code; t.string :kind }
  end
  3.times { |i| ActiveRecord::Base.connection_pool.with_connection { |c| c.execute("INSERT INTO posts (title, code, kind) VALUES ('#{tag}#{i}', 'c#{i}', 'k#{i}')") } }
end
tables("a")

class Post < ActiveRecord::Base; end
class ByCode < ActiveRecord::Base
  self.table_name = "posts"
end
class Scoped < ActiveRecord::Base
  self.table_name = "posts"
end
class Own < ActiveRecord::Base
  self.table_name = "posts"
  def self.primary_key = Thread.current[:own_key] || "id"
end

def attempt
  yield
rescue => e
  "#{e.class}: #{e.message.lines.first.strip}"
end
def warm(model) = 3.times { model.find_by(title: "a1"); attempt { model.find(1) } }

puts "== primary key"
warm(ByCode)
ByCode.primary_key = "code"
p attempt { ByCode.find("c1").title }, attempt { ByCode.find(1) }

puts "== a key of the model's own"
warm(Own)
p attempt { Own.find(2).title }
Thread.current[:own_key] = "code"
p attempt { Own.find("c2").title }
Thread.current[:own_key] = nil
p attempt { Own.find(2).title }

puts "== default scope"
warm(Scoped)
class Scoped
  default_scope { where(title: "a2") }
end
p attempt { Scoped.find(1) }, attempt { Scoped.find(3).title }, Scoped.unscoped { Scoped.find(1).title }

puts "== scoping"
warm(Post)
p Post.where(title: "a0").scoping { [attempt { Post.find(2) }, attempt { Post.find(1).title }] }
p attempt { Post.find(2).title }

puts "== inheritance column"
warm(Post)
p Post.find(1).class
Post.inheritance_column = "kind"
p attempt { Post.find(1) }
Post.inheritance_column = "type"
p attempt { Post.find(1).kind }

puts "== callbacks"
Post.after_find { |r| puts "found #{r.id}" }
Post.find(2)
Post.where(id: [1, 3]).to_a

puts "== strict loading"
p Post.find(1).strict_loading?
Post.strict_loading_by_default = true
p Post.find(1).strict_loading?, Post.where(id: 2).first.strict_loading?
Post.strict_loading_by_default = false
p Post.find(1).strict_loading?

puts "== another database"
warm(Scoped)
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: "#{DIR}/b.sqlite3")
tables("b")
p ByCode.find("c1").title, Own.find(1).title, Post.where(id: 3).first.title

puts "== connected_to"
class Record < ActiveRecord::Base
  self.abstract_class = true
  connects_to database: {
    writing: { adapter: "sqlite3", database: "#{DIR}/a.sqlite3" }, reading: { adapter: "sqlite3", database: "#{DIR}/b.sqlite3" }
  }
end
class Note < Record
  self.table_name = "posts"
end
p Note.find(1).title
p Note.connected_to_stack.size, Record.connected_to(role: :reading) { [Note.find(1).title, Note.count] }, Note.find(1).title
p attempt { Record.connected_to(role: :reading) { Note.create!(title: "no") } }
p Thread.new { Note.find(2).title }.value
Record.remove_connection
p attempt { Note.find(1) }.to_s[/\A\w+(::\w+)*/]
