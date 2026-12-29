require "active_record"
DB = File.join(ENV["TMPDIR"] || "/tmp", "rubeam_pool_test.sqlite3")
[DB, DB + "-wal", DB + "-shm"].each { |f| File.delete(f) if File.exist?(f) }
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: DB, pool: 2, checkout_timeout: 0.3)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:users) { |t| t.string :name; t.integer :age } }
class User < ActiveRecord::Base
end
User.create!(name: "main", age: 1)
p User.count
ActiveRecord::Base.connection_handler.clear_active_connections!
r = 5.times.map { |i| Thread.new { User.with_connection { User.create!(name: "t#{i}", age: i); User.count > 0 } } }.map(&:value)
p r, User.with_connection { User.count }
t = Thread.new { User.with_connection { |c| raise "boom" } }
begin
  t.value
rescue => e
  p e.message
end
p User.with_connection { User.count }
# a rolled back transaction
User.transaction { User.create!(name: "gone"); raise ActiveRecord::Rollback }
p User.where(name: "gone").count
# nobody gives a connection back
hold = 2.times.map { Thread.new { User.with_connection { sleep 1 } } }
sleep 0.2
begin
  Thread.new { User.with_connection { User.count } }.value
rescue => e
  p e.class
end
hold.each(&:join)
p User.with_connection { User.count }
# a connection that was closed under who holds it
c = ActiveRecord::Base.lease_connection
c.select_value("select 1")
ActiveRecord::Base.connection_pool.disconnect!
p c.active?
