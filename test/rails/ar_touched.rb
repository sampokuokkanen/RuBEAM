# What a loaded record says has changed when only some of its attributes were
# read or assigned: columns changed in place, the model's own attributes and
# their defaults, partial selects, forced changes, and saves one after another.
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:notes) do |t|
    t.string :title
    t.text :body
    t.json :tags
    t.integer :votes, default: 0
    t.datetime :seen_at
    t.timestamps
  end
end
class Note < ActiveRecord::Base
  attribute :mood, :string, default: "calm"
  attribute :extra, :integer
  attribute :draft, :boolean, default: -> { true }
end
class Full < ActiveRecord::Base
  self.table_name = "notes"
  self.partial_updates = false
end
class Plain < ActiveRecord::Base
  self.table_name = "notes"
  serialize :body, coder: JSON
end

def show(what, value) = puts("#{what}: #{value.inspect}")
def names(n) = [n.changed, n.has_changes_to_save?, n.changed_attribute_names_to_save, n.changes.keys, n.changed_attributes.keys]
TIMES = %w[created_at updated_at]

Note.create!(title: "a", body: "b", tags: { "k" => [1] }, votes: 1)
n = Note.find(1)
show "loaded", names(n)
show "read", [n.title, n.tags, n.votes, names(n)]
n.title = "a"
show "the same", names(n)
n.votes = "1"
show "the same, as text", names(n)
n.votes = 2
show "assigned", [names(n), n.changes, n.votes_was]
n.save!
show "saved", [names(n), n.saved_changes.except(*TIMES), n.previous_changes.keys, n.votes, n.title]
show "attributes", n.attributes.except(*TIMES)
n.save!
show "again", [names(n), n.saved_changes]

n = Note.find(1)
show "own", [n.mood, n.extra, n.draft, names(n)]
n.mood = "wild"
show "own, assigned", [names(n), n.changes, n.save!, n.mood, names(n), n.saved_changes.keys]
n = Note.find(1)
n.save!
show "own, after a save", [names(n), n.mood, n.draft, n.saved_changes]

n = Note.find(1)
n.title += "!"
n.tags = n.tags.merge("z" => nil)
show "tags", [names(n), n.changes]
n.save!
show "tags, saved", [Note.find(1).tags, n.tags, names(n)]
n.tags = { "k" => [1], "z" => nil }
show "tags, equal", names(n)

n = Note.select(:id, :title).find(1)
show "part", [names(n), n.has_attribute?(:votes), (begin; n.votes; rescue ActiveModel::MissingAttributeError => e; e.message; end)]
n.title = "part"
show "part, saved", [names(n), n.save!, names(n), n.attributes.except(*TIMES)]
n = Note.select("notes.*, votes + 1 AS more").find(1)
show "more", [n.more, names(n)]
n.votes = 5
show "more, saved", [n.save!, n.more, n.votes, n.attributes.keys.sort]

n = Note.find(1)
n.title_will_change!
show "forced", [names(n), n.changes]
n.save!
show "forced, saved", [names(n), n.saved_changes.keys]
n.votes = 9
n.restore_attributes
show "restored", [names(n), n.votes]
n.votes = 9
n.clear_changes_information
show "cleared", [names(n), n.votes, Note.find(1).votes]
n.reload
show "reloaded", [names(n), n.votes]

3.times { |i| n.votes = 20 + i; n.save!; show("in a row #{i}", [n.votes_before_last_save, n.votes, names(n), Note.find(1).votes]) }
n.seen_at = "2026-01-02 03:04:05.123456789"
show "time", [n.seen_at, n.save!, n.seen_at, Note.find(1).seen_at == n.seen_at, names(n)]
n.title = nil
show "nil", [n.changes, n.save!, n.title, Note.find(1).title, names(n)]
Note.transaction { n.update!(votes: 50); raise ActiveRecord::Rollback }
show "rolled back", [n.votes, n.save!, Note.find(1).votes]
n.becomes(Full).then { |f| show "becomes", names(f) }
d = Note.find(1).dup
show "dup", [names(d), d.save!, names(d), d.mood]
n.update_columns(votes: 60)
show "update_columns", [names(n), n.votes]
n.increment(:votes)
show "increment", [names(n), n.touch, names(n), n.votes]
n.freeze
show "frozen", [names(n), n.votes]

f = Full.find(1)
f.votes = 70
show "all columns", [f.save!, f.saved_changes.except(*TIMES), names(f)]
x = Plain.new(body: { "a" => 1 })
show "serialized", [x.save!, names(x), Plain.find(x.id).body, names(Plain.find(x.id))]
x = Plain.find(x.id)
x.body = x.body.merge("b" => 2)
show "serialized, assigned", [names(x), x.save!, names(x), Plain.find(x.id).body]
