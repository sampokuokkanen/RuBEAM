# SafeBuffer#gsub and sub with a block, which reads what was matched
require "active_support/all"
text = "a1 b22 <c>".html_safe
%i[gsub sub].each do |name|
  made = [text.public_send(name, /[a-z](\d+)/) { "#{$1}:#{$&}:#{$~[1].size}" }, text.public_send(name, /\d/) { |d| (d.to_i + 1).to_s },
          text.public_send(name, "<c>") { |s| s.upcase }, text.public_send(name, /\d/, "#"), text.public_send(name, /(?<n>\d)/, '[\\k<n>]')]
  made.each { |t| p [t, t.class, t.html_safe?] }
end
copy = +"a1".html_safe
copy.gsub!(/(\d)/) { "#{$1}#{$1}" }
p copy, copy.html_safe?, text
