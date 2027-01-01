# needs the gem base64 0.3.0
# The base64 gem, whose methods are the VM's here: every length, what isn't valid, and other kinds of String
require "base64"
require "active_support"
require "active_support/core_ext/string/output_safety"
(0..7).each do |n|
  s = (0...n).map { |i| (250 + i * 3) % 256 }.pack("C*")
  a, b, c = Base64.strict_encode64(s), Base64.urlsafe_encode64(s), Base64.urlsafe_encode64(s, padding: false)
  p [a, b, c, Base64.encode64(s), Base64.strict_decode64(a).bytes == s.bytes, Base64.urlsafe_decode64(b).bytes == s.bytes, Base64.urlsafe_decode64(c).bytes == s.bytes]
end
["YQ", "YQ=", "YQ==", "YR==", "YR", "Y Q==", "YQ==\n", "+/+/", "-_-_", "-/+_", "====", "=", "", "a", "é", "YWI=", "YWJ=", "YWJ"].each do |s|
  p [s, *%i[strict_decode64 urlsafe_decode64 decode64].map { |m| Base64.send(m, s).bytes rescue "error" }]
end
p Base64.urlsafe_encode64("a?>".html_safe).class, Base64.strict_encode64("ab".html_safe), Base64.urlsafe_encode64("ab", padding: nil)
%i[strict_encode64 urlsafe_encode64 strict_decode64 urlsafe_decode64].each { |m| Base64.send(m, nil) rescue p "error" }
