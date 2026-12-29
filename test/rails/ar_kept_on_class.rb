# Records that a class or a constant keeps can be read in every thread. (Each request is a
# thread of its own.) The main program can change them, for all; a thread can't (CRuby: it
# can), whichever thread stored them.
require "active_record"
DB = File.join(ENV["TMPDIR"] || "/tmp", "rubeam_kept_on_class.sqlite3")
[DB, DB + "-wal", DB + "-shm"].each { |f| File.delete(f) if File.exist?(f) }
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: DB, pool: 5)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:settings) { |t| t.string :name; t.integer :n, default: 0; t.timestamps }
  create_table(:tags) { |t| t.integer :setting_id; t.string :text }
end
class Tag < ActiveRecord::Base; belongs_to :setting; end
class Holding
  attr_reader :records
  def initialize(records) = @records = records
  def names = @records.map(&:name)
end
class Setting < ActiveRecord::Base
  has_many :tags
  validates :name, presence: true
  class_attribute :fallback
  @@by_name = {}
  def self.default = @default ||= first
  def self.with_tags = @with_tags ||= includes(:tags).order(:id).to_a
  def self.lazy = @lazy ||= where(n: 0).order(:id)
  def self.named(name) = @@by_name[name] ||= find_by(name: name)
  def self.holding = @holding ||= Holding.new(order(:id).to_a)
  def self.asker = @asker ||= (it = find_by(name: "b"); -> { it.name })
  def self.reset = @default = nil
end
def t = p(Thread.new { yield }.value)

%w[a b c].each { |name| Setting.create!(name: name).tags.create!(text: "of #{name}") }
2.times do
  t { [Setting.default.name, Setting.default.id, Setting.default.created_at.class, Setting.default == Setting.first] }
  t { Setting.default.tags.map(&:text) }
  t { Setting.with_tags.map { |s| [s.name, s.tags.loaded?, s.tags.map { |tag| [tag.text, tag.setting.name] }] } }
  t { Setting.lazy.map(&:name) }
  t { [Setting.named("b").name, Setting.named("c").name, Setting.named("none")] }
  t { [Setting.holding.names, Setting.asker.call] }
  t { [Setting.default.as_json.keys, Setting.default.changed?, Setting.default.persisted?] }
end

# changed by the main program, and so for all
t { Setting.default.tags.size }
Setting.default.name = "changed"
t { [Setting.default.name, Setting.default.changed?, Setting.default.changes, Setting.first.name] }
Setting.default.save!
t { [Setting.default.name, Setting.default.changed?, Setting.first.name, Setting.default.saved_changes.key?("name")] }
p Setting.default.update(name: "")
t { [Setting.default.errors.full_messages, Setting.default.name] }
Setting.default.reload
t { Setting.default.name }
Setting.transaction { Setting.default.update!(name: "undone"); raise ActiveRecord::Rollback }
t { [Setting.default.new_record?, Setting.default.persisted?] }
p Setting.default.reload.name
Setting.default.tags.create!(text: "new")
t { [Setting.default.tags.size, Setting.default.tags.map(&:text)] }
Setting.default.increment!(:n)
t { Setting.default.n }
Setting.named("c").destroy
t { [Setting.named("c").destroyed?, Setting.exists?(name: "c")] }

# a save that raises, one whose callback changes the record, and one that stores it elsewhere
KEYS = Concurrent::Map.new
class Setting
  before_save { raise "no" if name == "raises" }
  after_save { Setting.default.n = 100 if name == "called back" }
  after_save { KEYS[self] = [self] if name == "stored" }
end
begin; Setting.default.update!(name: "raises"); rescue => e; p e.message; end
t { [Setting.default.name, Setting.default.changed?] }
Setting.default.update!(name: "called back")
t { [Setting.default.name, Setting.default.n, Setting.default.changes] }
Setting.default.update!(name: "stored", n: 1)
t { [KEYS.keys.map(&:name), KEYS.values.map { |v| v[0].n }] }

# a constant, a class_attribute, one that's replaced, and one not saved yet
FIRST = Setting.first
Setting.fallback = Setting.find_by(name: "b")
t { [FIRST.name, Setting.fallback.name] }
class Setting
  def self.draft = @draft ||= new(name: "draft")
end
t { [Setting.draft.new_record?, Setting.draft.valid?, Setting.draft.changes, Setting.draft.tags.to_a] }
Setting.draft.save!
t { [Setting.draft.persisted?, Setting.find(Setting.draft.id).name] }
old = Setting.default
Setting.reset
Setting.default.n = 7
t { [old.n, Setting.default.n] }

# many threads that ask for the same first
class Setting
  def shouted = @shouted ||= name.upcase
end
20.times.map { Thread.new { [Setting.default.tags.map(&:text), Setting.default.shouted, Setting.default.valid?, Setting.default.attributes.size] } }.map(&:value).uniq.each { |v| p v }

# a copy of one, and one loaded again, are the thread's own
t { x = Setting.default.dup; x.name = "copy"; x.save!; x.destroy; [x.name, Setting.default.name] }
t { x = Marshal.load(Marshal.dump(Setting.default)); x.name = "m"; [x.name, Setting.default.name] }
t { x = Setting.find(Setting.default.id); x.update!(n: 3); [x.n, Setting.default.n] }
t { x = Tag.create!(setting: Setting.default, text: "own"); r = x.setting_id; x.destroy; r }

# what a thread can't do
class Setting
  attr_accessor :extra
  has_one :info, class_name: "Tag"
  belongs_to :parent, class_name: "Setting", foreign_key: :n, optional: true
  def self.loaded = @loaded ||= includes(:tags, :info).first
end
t { [Setting.loaded.tags.size, Setting.loaded.info.text] }
def refused(what)
  if RUBY_ENGINE == "rubeam"
    puts "#{what}: " + Thread.new { begin; yield; "changed"; rescue NotImplementedError => e; e.message[/refused|every thread reads the same one/] || e.message; end }.value
  else
    puts "#{what}: every thread reads the same one"
  end
end
refused("name=") { Setting.default.name = "x" }
refused("extra=") { Setting.default.extra = 1 }
refused("name_will_change!") { Setting.default.name_will_change! }
refused("clear_changes") { Setting.default.clear_changes_information }
refused("update!") { Setting.default.update!(name: "x") }
refused("save") { Setting.default.save }
refused("touch") { Setting.default.touch }
refused("update_columns") { Setting.default.update_columns(name: "x") }
refused("increment!") { Setting.default.increment!(:n) }
refused("reload") { Setting.default.reload }
refused("destroy") { Setting.default.destroy }
refused("delete") { Setting.default.delete }
refused("with_lock") { Setting.loaded.with_lock { 1 } }
refused("create_parent!") { Setting.default.create_parent!(name: "x") }
refused("tags <<") { Setting.loaded.tags << Tag.new(text: "x") }
refused("tags.build") { Setting.loaded.tags.build(text: "x") }
refused("tags.create!") { Setting.loaded.tags.create!(text: "x") }
refused("tags.delete") { Setting.loaded.tags.delete(Setting.loaded.tags.first) }
refused("tags.delete_all") { Setting.loaded.tags.delete_all }
refused("tags.destroy_all") { Setting.loaded.tags.destroy_all }
refused("tags.reload") { Setting.loaded.tags.reload.size }
refused("tag.text=") { Setting.loaded.tags.first.text = "x" }
refused("create_info!") { Setting.loaded.create_info!(text: "x") }
refused("its own") { FALLBACK = Setting.first; FALLBACK.name = "x" }
p Setting.pluck(:name).sort, Tag.pluck(:text).sort

# stored by a callback, or in a transaction that goes on
class Setting
  class << self; attr_accessor :last, :in_transaction, :undone; end
  after_create { Setting.last = self if name == "by callback" }
  after_save { self.extra = "after" if name == "by callback" }
end
t { Setting.create!(name: "by callback").persisted? }
t { l = Setting.last; [l.name, l.extra, l.new_record?, l.changed?, l.id == Setting.find_by(name: "by callback").id, l.previously_new_record?] }
t { Setting.transaction { Setting.in_transaction = Setting.create!(name: "in one"); Setting.create!(name: "another") }.name }
t { l = Setting.in_transaction; [l.name, l.persisted?, l.new_record?, l.changed?] }
t { Setting.transaction { Setting.undone = Setting.create!(name: "undone"); raise ActiveRecord::Rollback } }
t { [Setting.undone.persisted?, Setting.undone.new_record?, Setting.exists?(name: "undone")] }

# what a method works out once is the thread's own, however it says so
class Setting
  def by_key(k) = (@by_key ||= {})[k] ||= "#{name} #{k}"
  def two_steps(k)
    @two_steps ||= {}
    @two_steps[k] ||= k + 1
  end
  def asked
    return @asked if defined?(@asked)
    @asked = Setting.find_by(name: "nobody")
  end
  def if_nil
    @if_nil = name.size if @if_nil.nil?
    @if_nil
  end
  def early
    return @early if @early
    @early = [name]
  end
  def counted = (@counted ||= 0; @counted += 1)
  def listed(x) = (@listed ||= []) << x
end
2.times { t { s = Setting.default; [s.by_key(1), s.by_key(2), s.by_key(1), s.two_steps(1), s.two_steps(2), s.asked, s.asked, s.if_nil, s.early, s.early] } }
refused("+= 1") { Setting.default.counted }
refused("<<") { Setting.default.listed(1) }
class Setting
  def bumped = @bumped = (@bumped || 0) + 1
  def toggle = @on = @on ? false : true
  def done
    return false if @done
    @done = true
  end
end
refused("(@x || 0) + 1") { Setting.default.bumped }
refused("@x ? false : true") { Setting.default.toggle }
refused("@done = true") { Setting.default.done }

# associations through others, a counter in the owner, and callbacks of a transaction
ActiveRecord::Schema.define do
  create_table(:people) { |t| t.string :name; t.integer :boss_id; t.integer :posts_count, default: 0 }
  create_table(:posts) { |t| t.integer :person_id; t.string :title }
  create_table(:groups) { |t| t.string :name }
  create_table(:members) { |t| t.integer :person_id; t.integer :group_id }
end
class Post < ActiveRecord::Base; belongs_to :person, optional: true, counter_cache: true; end
class Member < ActiveRecord::Base; belongs_to :person, autosave: true; belongs_to :group; end
class Group < ActiveRecord::Base; has_many :members; end
class Person < ActiveRecord::Base
  has_many :posts
  has_many :members
  has_many :groups, through: :members
  has_one :member
  has_one :group, through: :member
  has_one :last_post, class_name: "Post"
  belongs_to :boss, class_name: "Person", optional: true
  after_commit { Person.committed = self if name == "committed" }
  class << self; attr_accessor :one, :full, :committed, :stored; end
  def a_post = last_post || build_last_post(title: "none yet")
end
ann = Person.create!(name: "ann", boss: Person.create!(name: "bob"))
ann.groups.create!(name: "g")
ann.posts.create!(title: "p")
Person.one = Person.find(ann.id)
Person.full = Person.includes(:groups, :group, :members, :posts, :boss).find(ann.id)
2.times do
  t { x = Person.full; [x.groups.map(&:name), x.groups.size, x.group_ids, x.group.name, x.groups.include?(Group.first), x.boss.name, x.valid?, x.changed_for_autosave?] }
  t { x = Person.one; [x.groups.map(&:name), x.groups.size, x.group.name, x.posts.size, x.boss.name, x.changed_for_autosave?] }
end
Person.stored = Person.includes(:last_post).find_by(name: "bob")
t { [Person.stored.a_post.title, Person.stored.a_post.title] }

def rows = [Post.where.not(person_id: nil).count, Member.count, Group.count]
p rows
refused("posts.clear") { Person.one.posts.clear }
refused("posts.create!") { Person.one.posts.create!(title: "x") }
refused("Post.create!") { Post.create!(person: Person.one, title: "x") }
refused("groups <<") { Person.full.groups << Group.new(name: "x") }
refused("groups.delete") { Person.full.groups.delete(Group.first) }
refused("groups=") { Person.full.groups = [] }
p rows

# one that wasn't loaded can get a record in a thread: the others will load it
t { Person.one.groups.create!(name: "i").persisted? }
t { Person.one.groups.map(&:name) }
t { Member.create!(person: Person.one, group: Group.first).person.name }

t { Person.create!(name: "committed").persisted? }
t { Person.transaction { Person.create!(name: "committed"); Person.create!(name: "other") }.name }
t { [Person.committed.name, Person.committed.persisted?, Person.committed.new_record?] }
t { Person.transaction { Person.stored = Person.create!(name: "in one") }.name }
t { x = Person.stored; [x.persisted?, x.changed?, x.saved_changes.keys] }
t { Person.transaction { Person.transaction(requires_new: true) { Person.stored = Person.create!(name: "inner"); raise ActiveRecord::Rollback }; Person.create!(name: "outer") }.name }
t { [Person.stored.persisted?, Person.exists?(name: "inner"), Person.exists?(name: "outer")] }

# a thread that goes on reading while the main program changes the record
asks, answers = Queue.new, Queue.new
reader = Thread.new do
  while asks.pop
    x = Person.one
    answers << [x.attributes.values_at("name", "boss_id"), x.changed?, x.changes.keys, x.boss&.name, x.posts.size, x.valid?]
  end
end
ask = -> { asks << true; p answers.pop }
ask.()
Person.one.name = "anne"
ask.()
Person.one.save!
ask.()
Person.one.update!(boss_id: Person.find_by(name: "outer").id)
ask.()
Person.one.posts.create!(title: "q")
ask.()
Person.one.posts.delete(Person.one.posts.first)
ask.()
asks << nil
reader.join

# what a method kept in a thread goes when the main program sets it
class Person
  attr_writer :size
  def size = @size ||= name.size
  def reload(*) = (@size = nil; super)
end
reader = Thread.new { answers << Person.one.size while asks.pop }
ask.()
Person.one.update!(name: "annabel")
Person.one.reload
ask.()
Person.one.size = 99
ask.()
Person.one.size = nil
ask.()
Person.one.size = nil
ask.()
asks << nil
reader.join

# one that a callback of its own save stores is read by others while the save goes on
class Person
  has_many :notes, class_name: "Post"
  before_save { notes.build(title: "n") if name == "slow" }
  after_save { (Person.stored = self; other = Thread.new { [Person.stored.name, Person.stored.persisted?, Person.stored.posts_count] }; p other.value) if name == "slow" }
end
t { Person.create!(name: "slow").notes.map(&:persisted?) }
t { [Person.stored.name, Person.stored.changed?, Person.stored.notes.map(&:persisted?)] }

# a block that listens for a moment doesn't keep what it reaches
t do
  x = Person.find(Person.one.id)
  heard = Queue.new
  ActiveSupport::Notifications.subscribed(->(*) { heard << x.name }, "sql.active_record") { Person.count }
  x.update!(name: "heard")
  [x.name, heard.size]
end

# what a request worked out of a record that it stored before its transaction ended is its
# own here (in Ruby everybody's)
def is(what, ruby, rubeam = ruby) = puts("#{what}: #{Thread.new { yield }.value == (RUBY_ENGINE == "rubeam" ? rubeam : ruby)}")
class Person
  def asked_by(who) = @asked_by ||= who
  def asker = @asked_by
  def tree(k)
    @tree ||= { all: {} }
    @tree[:all][k] ||= k.to_s
  end
  def leaf = @tree[:all][:c] ||= 1
  def tree_keys = @tree&.dig(:all)&.keys
  def lists(k) = (@lists ||= {})[k] ||= k.to_s
  def list_keys = @lists&.keys
  def branch = (@state = :new; @children = [])
  def state=(s)
    @state = s
  end
end
t { Person.transaction { x = Person.create!(name: "outer"); Person.stored = x; [x.asked_by(:me), x.asker] } }
t { [Person.stored.name, Person.stored.persisted?] }
is("asker", :me, nil) { Person.stored.asker }
is("asked_by", :me, :other) { Person.stored.asked_by(:other) }

# a hash in a hash, an entry that the program adds, and a record with a @state
x = Person.create!(name: "tree")
x.tree(:a)
x.lists(:a)
x.branch
Person.stored = x
t { [Person.stored.tree(:a), Person.stored.tree_keys] }
refused("nested ||=") { Person.stored.tree(:b) }
refused("nested ||=, by its keys") { Person.stored.leaf }
asks, tells = Queue.new, Queue.new
reader = Thread.new { Person.stored.lists(:b); asks << 1; tells.pop; Person.stored.list_keys }
asks.pop
Person.stored.lists(:c)
tells << 1
p reader.value.include?(:c)
refused("state=") { Person.stored.state = :old }

# a class made at run time
Made = Class.new(ActiveRecord::Base) { self.table_name = "settings" }
class Holding
  def self.made = @made ||= Made.first
end
2.times { t { Holding.made.name } }
