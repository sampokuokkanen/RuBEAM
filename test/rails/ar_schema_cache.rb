# What the schema cache keeps, for this thread and new ones, and when it asks again
require "active_record"
require "tmpdir"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: File.join(Dir.mktmpdir, "s.db"), pool: 5, timeout: 5000)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:marks) { |t| t.string :name, index: { unique: true }; t.integer :n }
  create_table(:pairs, id: false) { |t| t.integer :a; t.integer :b }
end

class Mark < ActiveRecord::Base; end
class Pair < ActiveRecord::Base; end

class Counter
  # (the schema's queries, by table)
  def self.count
    n = 0
    sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |e| n += 1 if e.payload[:name] == "SCHEMA" }
    yield
    n
  ensure
    ActiveSupport::Notifications.unsubscribe(sub)
  end
end

def cache = ActiveRecord::Base.schema_cache
def shape(t) = [cache.primary_keys(t), cache.columns(t).map(&:name), cache.columns_hash(t).keys, cache.indexes(t).map(&:name), cache.data_source_exists?(t)]

p shape("marks"), shape("pairs")
p cache.primary_keys("nothing"), cache.indexes("nothing"), cache.data_source_exists?("nothing")
p Counter.count { shape("marks"); shape("pairs"); cache.primary_keys("nothing") }
p Thread.new { shape("marks") }.value == shape("marks")

p Mark.insert_all([{ name: "a", n: 1 }, { name: "b", n: 2 }]).rows.size
p Counter.count { Mark.insert_all([{ name: "c", n: 3 }]) }
p Mark.insert_all([{ name: "a", n: 9 }], unique_by: :name).rows
Mark.upsert_all([{ name: "a", n: 9 }, { name: "d", n: 4 }], unique_by: :name)
p Mark.order(:name).pluck(:name, :n)
p Pair.insert_all([{ a: 1, b: 2 }]).rows, Pair.count

# a change of the schema is seen here and in new threads
ActiveRecord::Schema.define do
  add_column :marks, :extra, :string
  add_index :marks, :n
  create_table(:nothing) { |t| t.string :x }
end
Mark.reset_column_information
p shape("marks"), shape("nothing")
p Thread.new { shape("marks") }.value == shape("marks"), Thread.new { shape("nothing") }.value == shape("nothing")
Mark.insert_all([{ name: "e", extra: "more" }])
p Mark.find_by(name: "e").extra
ActiveRecord::Schema.define { drop_table :nothing }
cache.clear!
p cache.data_source_exists?("nothing"), Thread.new { cache.data_source_exists?("nothing") }.value
