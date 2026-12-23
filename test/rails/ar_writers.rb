# Many threads writing to one SQLite file, which lets in one writer at a time:
# they wait their turn, up to the connection's timeout, whatever the pool's size
require "active_record"
require "tmpdir"

DIR = Dir.mktmpdir
CONFIG = { adapter: "sqlite3", database: File.join(DIR, "w.db"), pool: 30 }
ActiveRecord::Base.establish_connection(**CONFIG, timeout: 10_000)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:marks) { |t| t.string :name; t.integer :n, default: 0 }
end

class Mark < ActiveRecord::Base
  validates :name, presence: true
end

def all(n) = n.times.map { |i| Thread.new { yield i } }.map(&:value)

counter = Mark.create!(name: "counter")
id = counter.id
p all(30) { |i| Mark.create!(name: "m#{i}").persisted? }.uniq
p all(30) { Mark.transaction { m = Mark.find(id); m.update!(n: m.n + 1) } }.uniq
p counter.reload.n
# writes without a transaction, and a transaction that starts by reading
p all(30) { Mark.where(id: id).update_all("n = n + 1") }.sum
p counter.reload.n
p Mark.where(name: "nobody").update_all(n: 1), Mark.where("name LIKE 'm1%'").delete_all, Mark.count

# errors and rollbacks give the turn to the next
p all(20) { |i|
  begin
    Mark.transaction do
      Mark.create!(name: "gone")
      raise "no" if i.even?
      raise ActiveRecord::Rollback
    end
  rescue => e
    e.message
  end
}.tally.sort_by(&:to_s)
p all(5) { Mark.create(name: "").errors.full_messages }.uniq
p Mark.transaction { Mark.transaction(requires_new: true) { Mark.create!(name: "x"); raise ActiveRecord::Rollback }; Mark.create!(name: "kept"); Mark.where(name: %w[x kept gone]).pluck(:name) }
begin
  Mark.connection.execute("INSERT INTO marks (id, name) VALUES (#{counter.id}, 'twice')")
rescue ActiveRecord::RecordNotUnique => e
  puts e.class
end
p all(3) { Mark.create!(name: "after").persisted? }

# a turn that doesn't come in time: SQLite's error
ActiveRecord::Base.establish_connection(**CONFIG, timeout: 50)
holder = Thread.new { Mark.transaction { Mark.create!(name: "held"); sleep 1.5 } }
sleep 0.5
begin
  Mark.create!(name: "late")
rescue ActiveRecord::StatementInvalid => e
  puts e.class, e.message
end
p Mark.where(name: "held").count
holder.join
p Mark.create!(name: "late").persisted?, Mark.where(name: "held").count
ActiveRecord::Base.connection_pool.disconnect!
