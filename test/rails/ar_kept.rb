# Queries written out in the program: Corundum keeps their statements
# (Corundum.KeptQueries). Each chain runs several times, with the values and
# models that must not be answered from a kept statement among them.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :authors, force: true do |t|
    t.string :name
  end
  create_table :posts, force: true do |t|
    t.string :title
    t.string :type
    t.integer :votes, default: 0
    t.boolean :live, default: true
    t.integer :author_id
  end
end

class Author < ActiveRecord::Base; end

class Post < ActiveRecord::Base
  belongs_to :author, optional: true
end

class Special < Post; end

class Popular < ActiveRecord::Base
  self.table_name = "posts"
  self.inheritance_column = nil
  default_scope { where("votes > 3") }
end

class Floor
  class << self
    attr_accessor :votes
  end
end

class Tenant < ActiveRecord::Base
  self.table_name = "posts"
  self.inheritance_column = nil
  def self.where(*args) = super.rewhere(votes: Floor.votes)
end

# not a model
class Shelf
  def self.order(by) = [by, :shelf].each
end

ann = Author.create!(name: "ann")
6.times { |i| (i.odd? ? Special : Post).create!(title: "t#{i % 3}", votes: i, live: i < 4, author: i == 2 ? ann : nil) }

# (schema lookups left out, see ar_events.rb)
ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _start, _finish, _id, payload|
  next if payload[:name] == "SCHEMA"
  binds = payload[:type_casted_binds]
  STDOUT.puts "  " + [payload[:name], payload[:sql], binds.respond_to?(:call) ? binds.call : binds, payload[:cached]].inspect
end

def show(label)
  r = yield
  puts "#{label}: #{r.map { |x| x.respond_to?(:id) ? "#{x.class} #{x.id}" : x.inspect }.join(", ")}"
rescue => e
  puts "#{label}: #{e.class}"
end

2.times { show("order") { Post.order(:id).to_a } }
show("order desc") { Post.order(votes: :desc, id: :asc).limit(2).to_a }
[3, 1, "2", 99, nil, [1, 2], 2..3, 2**70, "x", true].each { |v| show("id #{v.inspect}") { Post.where(id: v).to_a } }
["t1", :t2, nil, 5].each { |v| show("title #{v.inspect}") { Post.where(title: v).order(:votes).to_a } }
[true, false, "0"].each { |v| show("live #{v.inspect}") { Post.where(live: v, title: "t0").to_a } }
[ann, nil].each { |v| show("author #{v.class}") { Post.where(author: v).to_a } }
show("two wheres") { Post.where(title: "t1").where(votes: 4).to_a }
show("subclass") { Special.order(:id).to_a }
show("subclass where") { Special.where(title: "t1").to_a }
show("no column") { Post.where(nope: 1).to_a }

# scopes in force
2.times { show("default scope") { Popular.order(:id).to_a } }
Post.where(live: false).scoping { show("scoping") { Post.order(:id).to_a } }
Special.where(live: false).scoping { show("scoping a subclass") { Post.order(:id).to_a + Special.order(:id).to_a } }
Popular.unscoped { show("unscoped") { Popular.order(:id).to_a } }
show("after scoping") { Post.order(:id).to_a }

# a model's own where
[1, 2].each { |n| Floor.votes = n; show("own where, #{n}") { Tenant.where(live: true).to_a } }

# values are computed once, in order, in the caller
def note(x) = (puts "note #{x}"; x)
2.times { Post.where(id: note(1), title: note("t0")).to_a }

# each result is its own
a = Post.where(id: 1).to_a
a.first.title = "changed"
a << nil
show("again") { Post.where(id: 1).to_a }
p Post.where(id: 1).to_a.first.title

# what was written since, and a column added since
Post.create!(title: "new", votes: 9)
show("after a write") { Post.where(votes: 9).to_a }
ActiveRecord::Schema.define { add_column :posts, :extra, :string, default: "e" }
Post.reset_column_information
p Post.where(id: 1).to_a.first.attributes.keys
show("new column") { Post.where(extra: "e").limit(1).to_a }

p Shelf.order(:id).to_a
