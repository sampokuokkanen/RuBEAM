# Without prepared statements (what query log tags turn on in a Rails app):
# values are written into the SQL, and kept statements are built from parts
# (StatementCache::PartialQueryCollector). Query log tags are appended.
require "active_record"

ActiveRecord.disable_prepared_statements = true
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :posts, force: true do |t|
    t.string :title
    t.integer :votes
  end
end

class Post < ActiveRecord::Base; end
3.times { |i| Post.create!(title: "post #{i}", votes: i * 2) }

ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _start, _finish, _id, payload|
  puts "  #{payload[:sql]}" if payload[:sql].start_with?("SELECT")
end

def run(label)
  puts label
  2.times do
    p Post.order(:id).to_a.map(&:title)
    p Post.where(id: 2).to_a.map(&:title)
    p Post.find(3).title
    p Post.find_by(title: "post 1")&.votes
    p Post.where(votes: 2..4).order(votes: :desc).limit(2).pluck(:title)
    p Post.where("votes > ?", 1).count
  end
end

run "plain"

ActiveRecord.query_transformers << ActiveRecord::QueryLogs
ActiveRecord::QueryLogs.tags = [:application]
ActiveRecord::QueryLogs.taggings = ActiveRecord::QueryLogs.taggings.merge(application: "Blog")
run "tagged"
