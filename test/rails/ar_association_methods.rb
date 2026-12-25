# methods of an association: has_many with a block, and extend:
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:rooms) { |t| t.string :name }
  create_table(:users) { |t| t.string :name }
  create_table(:memberships) { |t| t.integer :room_id; t.integer :user_id; t.string :involvement }
  create_table(:notes) { |t| t.integer :room_id; t.string :text }
end

class User < ActiveRecord::Base; end

class Membership < ActiveRecord::Base
  belongs_to :room
  belongs_to :user
end

module Recent
  def latest(n = 1) = order(id: :desc).limit(n).map(&:text)
end

class Note < ActiveRecord::Base
  belongs_to :room
end

class Room < ActiveRecord::Base
  LEVEL = "mentions"
  has_many :memberships, dependent: :delete_all do
    def grant_to(users)
      room = proxy_association.owner
      Membership.insert_all(Array(users).collect { |user| { room_id: room.id, user_id: user.id, involvement: LEVEL } })
    end

    def revoke_from(users)
      destroy_by user: users
    end

    def revise(granted: [], revoked: [])
      transaction do
        grant_to(granted) if granted.present?
        revoke_from(revoked) if revoked.present?
      end
    end
  end
  has_many :users, through: :memberships
  has_many :notes, -> { order(:id) }, extend: Recent
end

class Closed < Room
  self.table_name = "rooms"
end

a, b, c = %w[a b c].map { |n| User.create!(name: n) }
room = Room.create!(name: "one")
room.memberships.grant_to([a, b])
p room.memberships.reload.map { |m| [m.user_id, m.involvement] }
room.memberships.revise(granted: [c], revoked: [a])
p room.memberships.reload.map(&:user_id), room.users.map(&:name)
p room.memberships.where(user_id: b.id).count, room.memberships.size
room.memberships.create!(user: a)
p room.memberships.count
%w[x y z].each { |t| room.notes.create!(text: t) }
p room.notes.latest, room.notes.latest(2), room.notes.map(&:text)
p Closed.find(room.id).memberships.respond_to?(:grant_to), room.users.respond_to?(:grant_to)
p room.memberships.is_a?(ActiveRecord::Associations::CollectionProxy)
