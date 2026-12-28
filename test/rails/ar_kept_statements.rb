# Statements of SQL given as text are kept with the connection, and a request or
# thread keeps the connection Rails gave back until its next query: neither may show.
require "active_record"
require "tmpdir"

DIR = Dir.mktmpdir
FILE = File.join(DIR, "kept.db")
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: FILE)
CONN = ActiveRecord::Base
def sql(s) = CONN.with_connection { |c| c.execute(s) }
def all(s, *binds) = CONN.with_connection { |c| r = c.select_all(s, "x", binds); [r.columns, r.rows] }

sql "CREATE TABLE things (id INTEGER PRIMARY KEY, name TEXT)"
sql "INSERT INTO things (name) VALUES ('a'), ('b'), ('c')"
class Thing < ActiveRecord::Base; end

puts "== the table changes between two runs of the same SQL"
S = "SELECT * FROM things ORDER BY id"
2.times { p all(S) }
sql "ALTER TABLE things ADD COLUMN size INTEGER DEFAULT 7"
2.times { p all(S) }
sql "ALTER TABLE things RENAME COLUMN size TO weight"
2.times { p all(S) }
sql "ALTER TABLE things DROP COLUMN weight"
p all(S)
sql "CREATE TABLE gone (x)"
2.times { p all("SELECT * FROM gone") }
sql "DROP TABLE gone"
2.times { begin; all("SELECT * FROM gone"); rescue ActiveRecord::StatementInvalid => e; puts e.message[/no such table: \w+/]; end }
sql "CREATE TABLE gone (y, z)"
sql "INSERT INTO gone VALUES (1, 2)"
2.times { p all("SELECT * FROM gone") }

puts "== more texts than are kept, and the first ones again"
p (1..200).sum { |i| all("SELECT #{i} AS n")[1][0][0] }
p all("SELECT 1 AS n"), all("SELECT 200 AS n"), all(S)
long = "SELECT 1 AS n WHERE 1 IN (#{(1..3000).to_a.join(", ")})"
2.times { p all(long) }

puts "== errors leave it usable"
2.times { begin; all("SELECT nope FROM things"); rescue ActiveRecord::StatementInvalid => e; puts e.message[/no such column: \w+/]; end }
2.times { begin; all("SELEC 1"); rescue ActiveRecord::StatementInvalid => e; puts e.message[/syntax error/]; end }
p all("SELECT count(*) AS n FROM things")
# (fails while it runs, not when it's prepared)
bad = "SELECT abs(-9223372036854775807 - id) FROM things ORDER BY id"
2.times { begin; all(bad); rescue ActiveRecord::StatementInvalid => e; puts e.message[/integer overflow/]; end }
p all(S)

puts "== the same SQL while its rows are gone through"
p all(S)[1].map { |id, _| all(S)[1].size + id }
p Thing.find_by_sql(S).map { |t| Thing.find_by_sql(S).last.name + t.name }

puts "== rows written in between"
Thing.create!(name: "d")
p all(S)[1].size, Thing.count, Thing.find_by_sql("SELECT * FROM things WHERE name = 'd'").map(&:name)
Thing.where(name: "d").delete_all
p all(S)[1].size, CONN.with_connection { |c| c.select_value("SELECT count(*) FROM things") }
Thing.transaction { Thing.create!(name: "e"); p all(S)[1].size; raise ActiveRecord::Rollback }
p all(S)[1].size

puts "== threads"
p 4.times.map { |i| Thread.new { [Thing.count, Thing.find(1).name, all(S)[1].size, all("SELECT #{i} AS n")[1]] } }.map(&:value)
Thread.new do
  Thing.count
  p CONN.connection_pool.active_connection?.nil?, Thing.lease_connection.select_value("SELECT 1"), CONN.connection_pool.active_connection?.nil?
  Thing.connection_pool.release_connection
  p CONN.connection_pool.active_connection?.nil?, Thing.count
end.join
# a write in one is seen in another that had read before
t = Thread.new { a = Thing.count; Thread.new { Thing.create!(name: "f") }.join; b = Thing.count; [a, b, Thing.last.name] }
p t.value
# a thread that fails, and one that's killed, after a query
begin; Thread.new { Thread.current.report_on_exception = false; Thing.count; raise "oops" }.join; rescue => e; p e.message; end
k = Thread.new { Thing.count; sleep }
sleep 0.05
k.kill
p k.join.class, Thing.count
# the pool stopped between a thread's queries
Thread.new { p Thing.count; CONN.connection_pool.disconnect!; p Thing.count, all(S)[1].size }.join
p Thing.count

puts "== hundreds that queried once and wait for something else"
idle = 300.times.map { Thread.new { Thing.count; sleep 1.5 } }
sleep 0.7
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
p 20.times.map { Thread.new { Thing.count } }.map(&:value).uniq
p Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0 < 0.5
idle.each(&:join)

puts "== a pool of the app's own size has all its connections for others"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: FILE, max_connections: 2, checkout_timeout: 5)
idle = 2.times.map { Thread.new { Thing.count; sleep 0.3; :idle } }
sleep 0.05
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
p 2.times.map { Thread.new { CONN.with_connection { |c| c.select_value("SELECT count(*) FROM things") } } }.map(&:value)
p Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0 < 0.2, idle.map(&:value)
FileUtils.remove_entry(DIR)
