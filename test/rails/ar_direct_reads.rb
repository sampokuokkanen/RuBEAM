# Reads take a direct path to SQLite: what's seen from outside it (events,
# errors, transactions, odd values, changed tables) is as in Rails.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:items) { |t| t.string :name; t.integer :n; t.binary :data; t.float :f }
end
class Item < ActiveRecord::Base; end

def show(what, v) = puts("#{what}: #{v.inspect}")
def attempt(what)
  show what, yield
rescue => e
  # (the first line: SQLite's caret under the error isn't in Corundum's message)
  show what, [e.class, e.message.lines.first.chomp.chomp(":"), e.cause.class, (e.sql if e.respond_to?(:sql))]
end

# (kept on the class: a subscriber's block has its own copy of a local)
module Seen
  @list = []
  def self.clear = @list = []
  def self.add(e) = @list += [e]
  def self.list = @list
end

def events
  Seen.clear
  sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |_, start, finish, _, pl|
    Seen.add([pl[:name], pl[:sql], pl[:type_casted_binds], pl[:row_count], pl[:affected_rows], pl[:cached], pl[:exception]&.first, pl[:async],
              pl[:allow_retry], pl[:transaction].nil?, pl[:connection].class, finish >= start])
  end
  yield
  Seen.list
ensure
  ActiveSupport::Notifications.unsubscribe(sub)
end

70.times { |i| Item.create!(name: "i#{i}", n: i, data: "\x00\xFF".b, f: i / 2.0) }

show "find", events { Item.find(3) }
show "kept", events { Item.where(n: 5).order(:id).to_a }
show "literal", events { Item.where("n > ?", 66).pluck(:name) }
show "count", events { Item.where(n: 1..4).count }
show "none", events { Item.where(n: 999).to_a }
show "transaction", events { Item.transaction { Item.find(1).update!(name: "x"); Item.find(1) } }.map { |e| [e[0], e[1][0, 20], e[3], e[4], e[9]] }

show "many rows", [Item.order(:id).to_a.size, Item.order(:id).last.n, Item.order(:id).pluck(:n).sum]
show "first of many, then all", [Item.order(:id).first.n, Item.order(:id).to_a.size, Item.order(:id).first.n]
show "types", Item.connection.select_all("SELECT id, name, n, f, n + 1 AS m FROM items WHERE id = 2").to_a
show "blob", Item.where(data: "\x00\xFF".b).count
show "nil", [Item.where(name: nil).to_a, Item.where(n: [1, nil]).pluck(:n)]
show "out of range", [Item.where(n: 2**70).to_a, Item.find_by(n: 2**70), Item.where(id: 2**70).count]
show "strings", [Item.find("4").n, Item.where(n: "7").pluck(:id), Item.find_by(name: "i9").n]

attempt("no such column") { Item.where("nope = 1").to_a }
attempt("no such table") { Item.connection.select_all("SELECT * FROM nowhere") }
show "failed event", events { Item.where("nope = 1").to_a rescue nil }.map { |e| [e[0], e[3], e[6]] }
show "after an error", Item.find(2).n
attempt("not found") { Item.find(999) }
attempt("read only") { ActiveRecord::Base.while_preventing_writes { [Item.find(5).n, Item.where(n: 6).pluck(:n)] } }
attempt("write, read only") { ActiveRecord::Base.while_preventing_writes { Item.create!(name: "no") } }
show "returning", Item.connection.select_all("INSERT INTO items (name, n) VALUES ('r', 500) RETURNING n").rows
show "there", Item.where(n: 500).count

show "cache", events { Item.cache { Item.find(3); Item.find(3); Item.where(n: 3).to_a; Item.where(n: 3).to_a } }.map { |e| [e[0], e[3], e[5]] }
show "unprepared", Item.connection.unprepared_statement { [Item.find(3).n, Item.where(n: 4).pluck(:id)] }

begin
  Item.transaction { Item.find(1).update!(n: 77); show("inside", Item.find(1).n); raise ActiveRecord::Rollback }
end
show "rolled back", Item.find(1).n

Item.connection.add_column(:items, :extra, :integer, default: 8)
Item.reset_column_information
show "new column", [Item.find(3).extra, Item.find(3).attributes.keys, Item.order(:id).first.extra]
