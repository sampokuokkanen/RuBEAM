# Threads that end while they have a connection: another gets its place, and what
# they had not committed is gone
require "active_record"
DB = File.join(ENV["TMPDIR"] || "/tmp", "rubeam_pool_deaths.sqlite3")
[DB, DB + "-wal", DB + "-shm"].each { |f| File.delete(f) if File.exist?(f) }
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: DB, pool: 2, checkout_timeout: 3)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:users) { |t| t.string :name } }
class User < ActiveRecord::Base; end
User.create!(name: "main")
ActiveRecord::Base.connection_handler.clear_active_connections!

3.times do |i|
  dying = 2.times.map { |j| Thread.new { User.with_connection { User.count; sleep } } }
  sleep 0.1
  dying.each(&:kill)
  dying.each(&:join)
  p 2.times.map { Thread.new { User.with_connection { User.count } } }.map(&:value)
end

# inside a transaction, which holds SQLite's one write lock
t = Thread.new { User.transaction { User.create!(name: "uncommitted"); sleep } }
sleep 0.2
t.kill
t.join
User.create!(name: "after")
p User.order(:id).pluck(:name)

# with a connection leased for good
4.times { |i| Thread.new { User.lease_connection; User.create!(name: "leased #{i}"); ActiveRecord::Base.connection_handler.clear_active_connections! }.join }
p User.count

# the pool again, after disconnect! while a thread still has a connection of it
going = Thread.new { User.with_connection { |c| sleep 0.3; c.select_value("SELECT 1") } }
sleep 0.1
p User.connection_pool.active_connection?.nil?
p going.value
ActiveRecord::Base.connection_pool.disconnect!
p User.count, 3.times.map { Thread.new { User.count } }.map(&:value)
