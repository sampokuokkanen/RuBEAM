# Noticed: a notifier's own Notification class, its methods, params and deliveries
# needs the gem noticed 2.9.3
ENV["DATABASE_URL"] = "sqlite3::memory:"
require_relative "noticed_app/config/application"
Rails.application.initialize!
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:people) { |t| t.string :name }
  create_table(:posts) { |t| t.string :title }
  create_table(:noticed_events) do |t|
    t.string :type
    t.belongs_to :record, polymorphic: true
    t.json :params
    t.integer :notifications_count
    t.timestamps
  end
  create_table(:noticed_notifications) do |t|
    t.string :type
    t.belongs_to :event, null: false
    t.belongs_to :recipient, polymorphic: true, null: false
    t.datetime :read_at
    t.datetime :seen_at
    t.timestamps
  end
end

ann, _quiet, bob = %w[Ann Quiet Bob].map { |n| Person.create!(name: n) }
post = Post.create!(title: "One")
event = CommentNotifier.with(record: post, text: "a rather long comment").deliver
p event.class, event.notifications_count, event.params
n = ann.notifications.first
p n.class, n.type, n.message, n.shout, n.url, n.record, n.read?
n.mark_as_read!
p Noticed::Notification.unread.count, Noticed::Notification.read.map(&:recipient_id)
PlainNotifier.deliver(bob)
m = bob.notifications.last
require_relative "noticed_app/support/notification"
p m.added
p m.class, m.message, m.is_a?(ApplicationNotifier::Notification), m.respond_to?(:url)
p CommentNotifier::Notification.ancestors.take_while { |a| a != Noticed::Notification }.grep(Class)
begin
  CommentNotifier.with(record: post).deliver(ann)
rescue Noticed::ValidationError => e
  p e.message
end
p PlainNotifier.required_param_names, PlainNotifier.delivery_methods, CommentNotifier.delivery_methods.keys, post.events.count
PingNotifier.with(n: 3).deliver([ann, bob])
p PingNotifier::Notification.superclass, Noticed::Event.count

# a constant of Admin isn't one of `module Admin::Reports`; and a Notification opened again
class Admin::Reports::WeeklyNotifier
  class Notification < ::ApplicationNotifier::Notification
    def message = "weekly, #{super}"
  end
end
Admin::Reports::WeeklyNotifier.deliver(ann)
w = ann.notifications.last
p w.class, w.message, w.shout, Admin::Reports::WeeklyNotifier.superclass, Admin::ApplicationNotifier.superclass

# a notifier found through the superclass of the class around it
class Staff
  class ApplicationNotifier < Noticed::Event
  end
  class Reports < ::Staff
  end
end
class Staff::Reports
  class DailyNotifier < ApplicationNotifier
    notification_methods do
      def message = "daily"
    end
  end
end
Staff::Reports::DailyNotifier.deliver(ann)
d = ann.notifications.last
p d.class, d.message, d.class.superclass
