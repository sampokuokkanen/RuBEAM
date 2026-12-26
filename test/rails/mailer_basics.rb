# Action Mailer: what an action builds, formats given in a block, defaults,
# callbacks, attachments, parameters and delivery
require "action_mailer"

ActionMailer::Base.delivery_method = :test

class ApplicationMailer < ActionMailer::Base
  default from: "app@example.com"
end

class NoticeMailer < ApplicationMailer
  default to: -> { params[:to] || "you@example.com" }, reply_to: "help@example.com"
  before_action { @greeting = "Hello" }
  after_action :stamp
  after_deliver { puts "delivered #{message.subject}" }

  def both
    mail(subject: "Both") do |format|
      format.text { render plain: "#{@greeting} in text" }
      format.html { render html: "<b>#{@greeting} in html</b>".html_safe }
    end
  end

  def one = mail(subject: "One", cc: %w[a@example.com b@example.com]) { |format| format.html { render plain: "one" } }

  def attached(name)
    attachments["#{name}.txt"] = "the notes"
    headers["X-Kind"] = "notes"
    mail(subject: "Attached", body: "See the file")
  end

  def nothing = nil

  private
    def stamp = headers["X-Stamp"] = "#{action_name} by #{self.class.mailer_name}"
end

m = NoticeMailer.both
p m.subject, m.from, m.to, m.reply_to, m.multipart?, m.mime_type
p m.parts.map { |x| [x.mime_type, x.body.to_s] }
p m.header["X-Stamp"].to_s

one = NoticeMailer.with(to: "me@example.com").one
p one.to, one.cc, one.body.to_s, one.mime_type

a = NoticeMailer.attached("notes")
p a.attachments.map(&:filename), a.attachments["notes.txt"].decoded, a.parts.map(&:mime_type), a["X-Kind"].to_s

m.deliver_now
one.deliver_now
NoticeMailer.nothing.deliver_now
p ActionMailer::Base.deliveries.map(&:subject)

begin
  m.deliver_later
rescue RuntimeError => e
  puts e.message[/\AYou've accessed the message/]
end
p NoticeMailer.action_methods.sort, ActionMailer::Base.smtp_settings[:port]
