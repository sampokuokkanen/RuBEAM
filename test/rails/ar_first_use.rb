# The first requests of a server arrive together: many threads that use a model
# nobody has used yet, each seeing all of its methods
require "active_record"
require "tmpdir"

DIR = Dir.mktmpdir
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: File.join(DIR, "first.db"), pool: 20)
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  %w[posts notes].each do |t|
    create_table(t) { |c| c.string :title; c.integer :votes, default: 0 }
    execute "INSERT INTO #{t} (title, votes) VALUES ('one', 1)"
  end
end

class Post < ActiveRecord::Base
end

class Note < ActiveRecord::Base
  validates :title, presence: true
end

def use(model)
  r = model.find(1)
  r.votes += 1
  [r.title, r.votes, r.votes_was, r.votes_changed?, r.title_changed?, r.valid?, model.new.title]
rescue Exception => e
  "#{e.class}: #{e.message[0, 100]}"
end

p 20.times.map { Thread.new { use(Post) } }.map(&:value).uniq
p 20.times.map { |i| Thread.new { use(i.even? ? Note : Post) } }.map(&:value).uniq.sort_by(&:to_s)
p 10.times.map { Thread.new { Post.find(1).title } }.map(&:value).uniq
ActiveRecord::Base.connection_pool.disconnect!
FileUtils.rm_rf(DIR)
