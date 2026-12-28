# SQL functions written in Ruby: SQLite calls the block for each row
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:users) { |t| t.string :name; t.integer :age } }
class User < ActiveRecord::Base; end
["Åsa", "ÅKE", "Straße", "Bob", nil].each_with_index { |n, i| User.create!(name: n, age: 20 + i) }

raw = ActiveRecord::Base.connection.raw_connection
flags = SQLite3::Constants::TextRep::UTF8 | SQLite3::Constants::TextRep::DETERMINISTIC
raw.define_function_with_flags("casefold", flags) { |text| text&.downcase(:fold) }
raw.define_function("plus") { |a, b| a + b }
raw.define_function("count_args") { |*args| args.size }
raw.define_function("kind") { |v| v.class.name }
raw.define_function("same") { |v| v }
raw.define_function("refuse") { |v| raise ArgumentError, "no #{v}" }
raw.define_function("list") { |v| [v] }
raw.define_function("big") { |v| 2**70 }

p User.where("casefold(name) LIKE casefold(?)", "%å%").order(:id).pluck(:name)
p User.where("casefold(name) = casefold(?)", "STRASSE").pluck(:name)
p User.order(Arel.sql("casefold(name)")).pluck(:name)
p raw.execute("SELECT plus(1, 2), plus(1.5, 2), plus('a', 'b'), count_args(), count_args(1, NULL, 'x')")
p raw.execute("SELECT kind(1), kind(1.5), kind('a'), kind(NULL), kind(x'ff00')")
p raw.execute("SELECT same(9223372036854775807), same(-1.25), same('é'), same(NULL), length(same(x'ff00')), typeof(same(x'ff00'))")

def attempt
  p yield
rescue Exception => e
  # (CRuby's ends in ":", and shows the place in the SQL)
  puts "#{e.class}: #{e.message.lines.first.chomp.chomp(":")}"
end
attempt { raw.execute("SELECT refuse(3)") }
attempt { User.where("refuse(age)").to_a }
attempt { raw.execute("SELECT plus(1)") }
attempt { raw.execute("SELECT list(1)") }
attempt { raw.execute("SELECT big(1)") }
attempt { raw.execute("SELECT no_such(1)") }
# (after an error the connection goes on)
p User.count, raw.execute("SELECT plus(2, 2)")

# in what writes: an UPDATE, a trigger, an index
User.where("casefold(name) = 'bob'").update_all("name = casefold(name) || plus('!', '?')")
p User.pluck(:name)
raw.execute("CREATE INDEX folded ON users (casefold(name))")
User.create!(name: "ZOË", age: 1)
p User.where("casefold(name) = 'zoë'").pluck(:name)
raw.execute("CREATE TRIGGER t AFTER INSERT ON users BEGIN UPDATE users SET age = plus(age, 100) WHERE id = new.id; END")
p User.create!(name: "T", age: 1).reload.age

# defined again, and many rows
raw.define_function("plus") { |a, b| a * b }
p raw.execute("SELECT plus(3, 4)")
p raw.execute("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000) SELECT sum(plus(i, 2)) FROM n")

# each connection has its own
other = SQLite3::Database.new(":memory:")
attempt { other.execute("SELECT casefold('A')") }
other.create_function("twice", 1) { |func, x| func.result = x * 2 }
p other.execute("SELECT twice(21)")
other.close

# several threads, each with a connection of its own, and a function that waits
threads = 4.times.map do |i|
  Thread.new do
    db = SQLite3::Database.new(":memory:")
    db.define_function("slow") { |x| sleep 0.01; x + i }
    db.execute("SELECT slow(1), slow(2)").first.then { |r| r.is_a?(Hash) ? r.values : r }.tap { db.close }
  end
end
p threads.map(&:value)
