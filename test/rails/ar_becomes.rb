# a record becoming another class keeps the type it's given, and what it then changes
require "active_record"
require "global_id"
require "active_support/core_ext/integer/time"
require "timeout"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:rooms) { |t| t.string :type; t.string :name }
  create_table(:memberships) { |t| t.integer :room_id; t.integer :user_id }
end
class Membership < ActiveRecord::Base
  belongs_to :room
end
class Room < ActiveRecord::Base
  has_many :memberships, dependent: :delete_all
  def open? = is_a?(Open)
  def leave_later
    room = open? ? becomes!(Closed) : self
    ids = transaction do
      room.save!
      room.memberships.pluck(:user_id).tap { room.memberships.delete_all }
    end
    [room.class.name, ids]
  end
end
class Open < Room; end
class Closed < Room; end
r = Open.create!(name: "a")
[1, 2].each { |i| Membership.create!(room: r, user_id: i) }
x = Room.find(r.id)
c = x.becomes(Closed)
p c.class.name, c.type, c.changed
c.type = "Closed"
p c.type, c.changed
c = Room.find(r.id).becomes!(Closed)
p c.type, c.changed, c.has_changes_to_save?
c.public_send("type=", "Closed")
p c.type, c.changed
c.name = "b"
p c.changed, c.save!, c.saved_changes.keys
p Room.find(r.id).class.name
o = Open.create!(name: "later")
[3, 4].each { |i| Membership.create!(room: o, user_id: i) }
p Room.find(o.id).leave_later
p Room.find(o.id).class.name, Membership.where(room_id: o.id).count

# a signed id's text, asked for more than once
SignedGlobalID.app = GlobalID.app = "rooms"
SignedGlobalID.verifier = ActiveSupport::MessageVerifier.new("secret")
Room.include GlobalID::Identification
sgid = Room.find(r.id).to_sgid(for: "x", expires_in: nil)
p sgid.to_s == sgid.to_s, sgid.to_param == sgid.to_s
p GlobalID::Locator.locate_signed(sgid.to_s, for: "x")&.name, GlobalID::Locator.locate_signed(sgid.to_s, for: "y")

p Timeout.timeout(5.seconds) { :in_time }
