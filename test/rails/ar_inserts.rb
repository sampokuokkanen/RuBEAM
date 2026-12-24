# What a create sends, says and answers, by the ways an INSERT can go
require "active_record"
require "tmpdir"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: File.join(Dir.mktmpdir, "i.db"), pool: 5, timeout: 5000)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:marks) { |t| t.string :name, null: false; t.integer :n, limit: 4; t.binary :data; t.json :info; t.string :state, default: "new"; t.timestamps null: true }
  add_index :marks, :name, unique: true
  create_table(:codes, id: :string) { |t| t.string :label }
  create_table(:pairs, id: false) { |t| t.integer :a; t.integer :b }
  create_table(:bare) { |t| t.integer :x }
end

class Mark < ActiveRecord::Base
  after_create { @log = "created #{id}" }
  attr_reader :log
end
class Code < ActiveRecord::Base; end
class Pair < ActiveRecord::Base; end
class Bare < ActiveRecord::Base
  self.table_name = "bare"
end

ActiveSupport::Notifications.subscribe("sql.active_record") do |e|
  pl = e.payload
  next if pl[:name] == "SCHEMA"
  casted = pl[:type_casted_binds]
  casted = casted.call if casted.respond_to?(:call)
  shown = casted.map { |v| v.to_s.match?(/\A\d{4}-/) ? "<time>" : v.is_a?(String) ? v : v.class == Integer || v.nil? ? v : "<#{v.class.name.split("::").last}>" }
  puts "  #{pl[:name]}: #{pl[:sql].gsub(/'\d{4}-[^']*'/, "<time>")} #{shown.inspect} rows #{pl[:row_count]} affected #{pl[:affected_rows]}#{" retry" if pl[:allow_retry]}#{" #{pl[:exception].first}" if pl[:exception]}"
end

def step(what)
  puts what
  r = yield
  puts "  => #{r.inspect}"
rescue => e
  puts "  => #{e.class}: #{e.message.lines.first}"
end

2.times { |i| step("plain") { m = Mark.create!(name: "a#{i}", n: i); [m.id, m.state, m.log, m.persisted?, m.created_at.class] } }
step("json, binary") { m = Mark.create!(name: "j", info: { "k" => [1, nil] }, data: "\xFF\x00".b); m = Mark.find(m.id); [m.info, m.data.bytes] }
step("own id") { Mark.create!(id: 77, name: "own").id }
step("string id") { Code.create!(id: "x1", label: "l").id }
step("no primary key") { Pair.create!(a: 1, b: 2).attributes }
step("no values") { Bare.create!.id }
step("not unique") { Mark.create!(name: "a0") }
step("null") { Mark.create!(name: nil) }
step("out of range") { Mark.create!(name: "big", n: 2**40) }
step("nested") do
  Mark.transaction do
    a = Mark.create!(name: "outer")
    Mark.transaction(requires_new: true) { Mark.create!(name: "inner"); raise ActiveRecord::Rollback }
    [a.persisted?, Mark.where(name: %w[outer inner]).pluck(:name)]
  end
end
step("rolled back") { Mark.transaction { Mark.create!(name: "gone"); raise ActiveRecord::Rollback }; Mark.exists?(name: "gone") }
step("caught in a transaction") do
  Mark.transaction do
    begin
      Mark.create!(name: "a0")
    rescue ActiveRecord::RecordNotUnique
      Mark.create!(name: "after").persisted?
    end
  end
end
step("read only") { ActiveRecord::Base.while_preventing_writes { Mark.create!(name: "no") } }
step("query cache") { Mark.cache { before = Mark.count; Mark.create!(name: "counted"); Mark.count - before } }
step("unprepared") { Mark.with_connection { |c| c.unprepared_statement { Mark.create!(name: "raw", n: 5).id == Mark.maximum(:id) } } }
step("save twice") { m = Mark.new(name: "twice"); [m.save, m.save, m.update(n: 3), m.reload.n] }
p Mark.order(:id).pluck(:name, :n)
