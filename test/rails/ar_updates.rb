# What an update and a destroy send, say and answer, by the ways they can go
require "active_record"
require "tmpdir"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: File.join(Dir.mktmpdir, "u.db"), pool: 5, timeout: 5000)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:marks) { |t| t.string :name, null: false; t.integer :n, limit: 4; t.binary :data; t.json :info; t.timestamps null: true }
  add_index :marks, :name, unique: true
  create_table(:codes, id: :string) { |t| t.string :label }
  create_table(:locks) { |t| t.string :label; t.integer :lock_version, default: 0 }
  create_table(:pairs) { |t| t.integer :shop; t.string :label }
  create_table(:tenants) { |t| t.integer :account; t.string :label }
end

class Mark < ActiveRecord::Base
  after_update { @log = "updated #{saved_changes.keys.inspect}" }
  after_destroy { @log = "destroyed" }
  attr_reader :log
end
class Code < ActiveRecord::Base; end
class Lock < ActiveRecord::Base; end
class Pair < ActiveRecord::Base
  query_constraints :shop, :id
end
class Tenant < ActiveRecord::Base
  default_scope -> { where(account: 1) }, all_queries: true
end

5.times { |i| Mark.create!(name: "m#{i}", n: i) }
Code.create!(id: "x1", label: "l")
Lock.create!(label: "l")
Pair.create!(shop: 3, label: "p")
Tenant.create!(account: 1, label: "t")

ActiveSupport::Notifications.subscribe("sql.active_record") do |e|
  pl = e.payload
  next if pl[:name] == "SCHEMA"
  casted = pl[:type_casted_binds]
  casted = casted.call if casted.respond_to?(:call)
  shown = casted.map { |v| v.to_s.match?(/\A\d{4}-/) ? "<time>" : v.is_a?(String) ? v : v.class == Integer || v.nil? ? v : "<#{v.class.name.split("::").last}>" }
  puts "  #{pl[:name].inspect}: #{pl[:sql].gsub(/'\d{4}-[^']*'/, "<time>")} #{shown.inspect} rows #{pl[:row_count]} affected #{pl[:affected_rows]}#{" retry" if pl[:allow_retry]}#{" #{pl[:exception].first}" if pl[:exception]}"
end

def step(what)
  puts what
  r = yield
  puts "  => #{r.inspect}"
rescue => e
  puts "  => #{e.class}: #{e.message.lines.first}"
end

m = Mark.find(1)
2.times { |i| step("plain") { [m.update!(n: 10 + i), m.log, m.n, m.changed?, m.saved_change_to_n] } }
step("no change") { [m.save!, m.log] }
step("two columns") { m.update!(name: "both", n: 1); m.reload.attributes.slice("name", "n") }
step("to nil") { m.update!(n: nil); m.reload.n }
step("json, binary") { m.update!(info: { "k" => [1, nil] }, data: "\xFF\x00".b); m.reload; [m.info, m.data.bytes] }
step("binary only") { m.update!(data: "\x01\xFE".b); m.reload.data.bytes }
step("string id") { c = Code.find("x1"); c.update!(label: "z"); c.reload.label }
step("change the id") { c = Code.find("x1"); c.update!(id: "x2"); Code.pluck(:id, :label) }
step("two conditions") { x = Pair.first; x.update!(label: "q"); x.destroy!; Pair.count }
step("lock") { a = Lock.first; b = Lock.first; a.update!(label: "a"); stale = begin; b.update!(label: "b"); rescue => e; e.class.name; end; [a.lock_version, stale, b.lock_version, Lock.first.label] }
step("scope for all") { t = Tenant.first; t.update!(label: "u"); t.destroy!; Tenant.count }
step("not unique") { m.update!(name: "m1") }
step("after it") { [m.name, m.reload.name] }
step("null") { m.update_column(:name, nil) }
step("out of range") { m.reload.update!(n: 2**40) }
step("gone") { a = Mark.find(5); Mark.where(id: 5).delete_all; [a.update(n: 9), a.log, a.destroy.destroyed?] }
step("touch") { m.reload.touch }
step("update_columns") { m.update_columns(n: 3, name: "cols"); m.reload.n }
step("increment!") { m.increment!(:n); m.reload.n }
step("update_all") { [Mark.where(n: 1..3).update_all("n = n + 1"), Mark.update_all(n: 7), Mark.where(id: nil).update_all(n: 1)] }
step("text") { Mark.with_connection { |c| [c.update("UPDATE marks SET n = 8 WHERE id < 3"), c.update("UPDATE marks SET n = 8 WHERE id < 0", "Named"), c.delete("DELETE FROM marks WHERE id = 4")] } }
step("text, not there") { begin; Mark.with_connection { |c| c.update("UPDATE nowhere SET n = 8") }; rescue ActiveRecord::StatementInvalid => e; e.class; end }
step("arel text") { Mark.with_connection { |c| c.update(Arel.sql("UPDATE marks SET n = ? WHERE id = ?", 4, 2), "Bound") } }
step("destroy") { a = Mark.find(3); a.destroy!; [a.log, a.destroyed?, Mark.exists?(3)] }
step("rolled back") { Mark.transaction { m.update!(n: 99); raise ActiveRecord::Rollback }; [m.n, m.reload.n] }
step("nested") do
  Mark.transaction do
    m.update!(n: 20)
    Mark.transaction(requires_new: true) { Mark.find(2).update!(n: 21); raise ActiveRecord::Rollback }
    Mark.order(:id).pluck(:n)
  end
end
step("read only") { ActiveRecord::Base.while_preventing_writes { m.update!(n: 0) } }
step("read only, text") { ActiveRecord::Base.while_preventing_writes { Mark.with_connection { |c| c.update("UPDATE marks SET n = 0") } } }
step("query cache") { Mark.cache { a = Mark.where(n: 55).count; m.reload.update!(n: 55); b = Mark.where(n: 55).count; Mark.where(n: 55).delete_all; [a, b, Mark.where(n: 55).count] } }
step("unprepared") { Mark.with_connection { |c| c.unprepared_statement { Mark.find(2).update!(n: 5) } }; Mark.find(2).n }
p Mark.order(:id).pluck(:name, :n)
