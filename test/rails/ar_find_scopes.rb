# What a find checks before it uses its kept statement: scopes in force, a
# default scope (declared, or its method defined),
# a find_by_sql of the model's own, and prepared statements turned off.
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:notes) { |t| t.string :title; t.boolean :hidden, default: false; t.string :type }
  create_table(:plains) { |t| t.string :title; t.boolean :hidden, default: false }
end

class Note < ActiveRecord::Base; end
class Memo < Note; end
class Plain < ActiveRecord::Base; end
class Declared < ActiveRecord::Base
  self.table_name = "plains"
  default_scope { where(hidden: false) }
end
class Overridden < ActiveRecord::Base
  self.table_name = "plains"
  def self.default_scope = where(hidden: false)
end
class Counted < ActiveRecord::Base
  self.table_name = "plains"
  def self.find_by_sql(...)
    puts "find_by_sql of Counted"
    super
  end
end

def show(name)
  puts "#{name}: #{yield.inspect}"
rescue ActiveRecord::RecordNotFound => e
  puts "#{name}: #{e.message}"
end

Note.create!(title: "a"); Memo.create!(title: "b")
Plain.create!(title: "shown"); Plain.create!(title: "hidden", hidden: true)

show("plain") { [Plain.find(1).title, Plain.find(2).title] }
show("columns") { Plain.find(2).attributes }
show("no such record") { Plain.find(3) }
show("not a number") { Plain.find("x") }
show("too large") { Plain.find(2**70) }
show("single table") { [Note.find(2).class, Memo.find(2).title] }
show("of another class") { Memo.find(1) }
show("scoping") { Plain.where(hidden: false).scoping { Plain.find(2) } }
show("scoping of another model") { Note.where(title: "a").scoping { Plain.find(2).title } }
show("scoping of the superclass") { Note.where(title: "a").scoping { Memo.find(2) } }
show("after scoping") { Plain.find(2).title }
show("declared") { Declared.find(2) }
show("declared, unscoped") { Declared.unscoped { Declared.find(2).title } }
show("overridden") { Overridden.find(2) }
show("own find_by_sql") { Counted.find(1).title }
show("unprepared") { Plain.connection.unprepared_statement { [Plain.connection.prepared_statements, Plain.find(1).title] } }
show("prepared again") { [Plain.connection.prepared_statements, Plain.find(1).title] }
ActiveSupport::Notifications.subscribed(->(e) { p [e.name, e.payload[:name], e.payload[:row_count], e.payload[:record_count], e.payload[:transaction].class] }, /active_record/) do
  Plain.find(1)
  Plain.transaction { Plain.find(2) }
end
