# The records of a list loaded through an association have its owner: in the models where nothing runs as they load,
# and what a list can be loaded with
require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:yards) { |t| t.string :name; t.integer :trees_count, default: 0 }
  create_table(:trees) { |t| t.integer :yard_id; t.string :name; t.integer :height }
  create_table(:buds) { |t| t.integer :tree_id; t.string :color }
end
class Yard < ActiveRecord::Base
  has_many :trees
  has_many :tall, -> { where("height > 1") }, class_name: "Tree", inverse_of: :yard
  has_many :alone, class_name: "Tree", inverse_of: false
  has_many :with_buds, -> { includes(:buds) }, class_name: "Tree", inverse_of: :yard
  has_many :buds, through: :trees
end
class Tree < ActiveRecord::Base
  belongs_to :yard
  has_many :buds
  scope :small, -> { where(height: ..1) }
end
class Bud < ActiveRecord::Base
  belongs_to :tree
end

QUERIES = Queue.new
ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| QUERIES << payload[:sql] unless payload[:name] == "SCHEMA" }
def queries(what)
  QUERIES.clear
  result = yield
  puts "#{what}: #{result.inspect} (#{QUERIES.size})"
rescue => e
  puts "#{what}: #{e.class}: #{e.message}"
end
def about(trees, yard) = trees.map { |t| [t.name, t.association(:yard).loaded?, t.yard.equal?(yard), t.yard&.name] }

yard = Yard.create!(name: "one")
3.times { |i| yard.trees.create!(name: "t#{i}", height: i).buds.create!(color: "c#{i}") }
Yard.create!(name: "empty")
Tree.create!(name: "no yard", height: 1)

2.times do |i|
  yard = Yard.find(1)
  queries("list #{i}") { about(yard.trees, yard) }
  queries("again") { about(yard.trees, yard) }
  queries("relation") { about(yard.trees.order(:id), yard) }
  queries("scope") { about(yard.trees.small, yard) }
  queries("limit") { about(yard.trees.order(id: :desc).limit(2).to_a, yard) }
  queries("tall") { about(yard.tall, yard) }
  queries("inverse_of: false") { about(yard.alone, yard) }
  queries("includes in the scope") { about(yard.with_buds, yard) + yard.with_buds.map { |t| t.buds.size } }
  queries("includes") { about(yard.trees.includes(:yard, :buds), yard) }
  queries("preload the owner") { about(yard.trees.preload(:yard), yard) }
  queries("eager_load") { about(yard.trees.eager_load(:buds), yard) }
  queries("joins") { about(yard.trees.joins(:buds), yard) }
  queries("without the key") { yard.trees.select(:id, :name).map { |t| [t.name, t.association(:yard).loaded?] } }
  queries("none") { about(yard.trees.none, yard) + about(yard.trees.where(id: 99), yard) + about(Yard.find(2).trees, yard) }
  queries("another's") { yard.trees.unscope(:where).order(:id).map { |t| [t.name, t.association(:yard).loaded?, t.yard&.name] } }
  queries("or") { yard.trees.or(Tree.where(yard_id: nil)).order(:id).map { |t| [t.name, t.association(:yard).loaded?] } }
  queries("readonly") { yard.trees.readonly.map { |t| [t.readonly?, t.yard.equal?(yard)] } }
  queries("through") { yard.buds.map { |l| [l.color, l.association(:tree).loaded?] } }
  queries("find_each") { yard.trees.find_each.map { |t| t.yard.equal?(yard) } }
  queries("a block") { yard.trees.order(:id).load { |t| t.name += "!" }.map { |t| [t.name, t.yard.equal?(yard)] } }
end

# what changes it later
yard = Yard.find(1)
trees = yard.trees.order(:id).to_a
trees[0].yard = Yard.find(2)
trees[1].yard_id = 2
trees[2].reload
queries("changed") { trees.map { |t| [t.yard.name, t.changed] } }
queries("through the owner") { yard.trees.order(:id).first.yard.update!(name: "renamed"); yard.name }
queries("built") { t = yard.trees.build(name: "new"); [t.yard.equal?(yard), yard.trees.load.map { |x| x.yard.equal?(yard) }] }
yard = Yard.find(1)
yard.id = 2
queries("the owner's key changed") { yard.trees.map(&:name) }

# strict loading, and an owner that isn't saved
yard = Yard.strict_loading.find(1)
queries("strict") { yard.trees.to_a.size }
queries("strict relation") { yard.trees.order(:id).map { |t| t.yard.name } }
yard = Yard.find(1)
queries("strict list") { yard.trees.strict_loading.map { |t| [t.strict_loading?, t.yard.name] } }
queries("new") { Yard.new.trees.to_a }

# a callback from here on
class Tree
  after_initialize { (@seen = association(:yard).loaded?) }
  attr_reader :seen
end
queries("callback") { yard.trees.order(:id).map(&:seen) + Yard.find(1).trees.map(&:seen) }

# a model's own methods that run as its records load, and look at the owner
class Leaf < ActiveRecord::Base
  self.table_name = "trees"
  belongs_to :yard
  attr_reader :seen
  def readonly! = (@seen = association(:yard).loaded?; super)
  def strict_loading!(...) = (@seen = association(:yard).loaded?; super)
end
class Twig < ActiveRecord::Base
  self.table_name = "trees"
  belongs_to :yard
  def self._load_from_sql(...) = super.each { |twig| (@seen ||= []) << twig.association(:yard).loaded? }
  def self.seen = @seen
end
class Yard
  has_many :leaves, class_name: "Leaf"
  has_many :twigs, class_name: "Twig"
end
queries("readonly!") { Yard.find(1).leaves.readonly.map(&:seen) + Yard.find(1).leaves.strict_loading.map(&:seen) + Yard.find(1).leaves.map(&:seen) }
queries("_load_from_sql") { Yard.find(1).twigs.to_a.size + Yard.find(1).twigs.order(:id).to_a.size }
p Twig.seen.uniq
