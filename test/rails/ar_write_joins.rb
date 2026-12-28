# delete_all and update_all of relations with joins, limits and groups: a subselect
require "active_record"
require "logger"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:rooms) { |t| t.string :kind; t.string :name }
  create_table(:users) { |t| t.string :name }
  create_table(:memberships) { |t| t.integer :room_id; t.integer :user_id; t.integer :level, default: 0 }
end

class Room < ActiveRecord::Base
  has_many :memberships
  scope :without_directs, -> { where.not(kind: "Direct") }
end

class User < ActiveRecord::Base
  has_many :memberships
end

class Membership < ActiveRecord::Base
  belongs_to :room
  belongs_to :user
  scope :without_direct_rooms, -> { joins(:room).merge(Room.without_directs) }
  scope :by_room, -> { includes(:room).joins(:room).order(rooms: { name: :desc }) }
end

users = %w[Ann Bob].map { |n| User.create!(name: n) }
rooms = %w[Open Direct Closed].map { |k| Room.create!(kind: k, name: "#{k} room") }
users.each { |u| rooms.each { |r| Membership.create!(room: r, user: u) } }

ActiveRecord::Base.logger = Logger.new($stdout, formatter: ->(_, _, _, m) { m.gsub(/\e\[\d+m/, "").sub(/ ?\(\d+\.\d+ms\)/, "").strip + "\n" })

ann, bob = users
p ann.memberships.by_room.map { |m| m.room.name }
p ann.memberships.order("rooms.name").joins(:room).pluck(:id)
p Membership.joins(:room).where(rooms: { kind: "Open" }).update_all(level: 2)
p Membership.order(:id).limit(2).update_all(level: 5)
p Membership.order(:id).pluck(:level)
p ann.memberships.without_direct_rooms.delete_all
p Membership.where(user: bob).order(id: :desc).limit(1).delete_all
p Membership.order(:id).pluck(:user_id, :room_id)
p Membership.distinct_on(:user_id).order(:user_id, id: :desc).map { |m| [m.user_id, m.room_id] }
