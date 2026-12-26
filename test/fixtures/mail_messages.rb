# The mail gem: messages built, delivered (:test) and parsed. Dates, ids and
# boundaries differ from run to run and are replaced.
require "mail"

def shown(message)
  message.to_s
    .gsub(/^(Date|Message-ID|Content-ID):.*/) { "#{$1}: x" }
    .gsub(/==_mimepart_[0-9a-zA-Z_-]+/) { |b| b.end_with?("--") ? "B--" : "B" }
end

m = Mail.new do
  from "a@example.com"
  to "Bob <b@example.com>"
  cc ["c@example.com", "d@example.com"]
  subject "Hej då"
  body "Hi there"
end
m["X-Tag"] = "one"
p m.to, m.cc, m.destinations, m.subject, m[:to].class, m["X-Tag"].value
m.delivery_method :test
m.deliver
p Mail::TestMailer.deliveries.size
puts shown(m)

m = Mail.new(to: "c@example.com", from: "a@example.com", subject: "Parts")
m.text_part = Mail::Part.new { body "plain" }
m.html_part = Mail::Part.new { content_type "text/html; charset=UTF-8"; body "<b>héj</b>" }
m.attachments["a.txt"] = "file\n"
p m.multipart?, m.parts.size, m.attachments.map(&:filename)
puts shown(m)

# there and back
r = Mail.new(m.to_s)
p r.mime_type, r.parts.map(&:mime_type), r.attachments.first.decoded
p r.text_part.decoded, r.html_part.decoded

r = Mail.read_from_string("From: Ann <ann@example.com>\r\nTo: b@example.com, \"C, D\" <c@example.com>\r\n" \
  "Subject: =?UTF-8?B?SGVqIGTDpQ==?= =?UTF-8?Q?_igen?=\r\nDate: Mon, 01 Dec 2025 10:00:00 +0000\r\n" \
  "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nb=C3=B6dy=\r\n text\r\n")
p r.from, r.to, r.subject, r.date.to_s, r.decoded.chomp, r.mime_type, r.charset
p r[:to].addrs.map { |a| [a.display_name, a.address, a.domain] }

field = r.header[:content_type]
field.parameters["format"] = "flowed"
puts field.encoded

begin
  Mail.new { to "b@example.com"; body "x"; delivery_method :test }.deliver
rescue ArgumentError => e
  puts e.message
end
