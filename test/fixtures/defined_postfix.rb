# `defined?(X).m` calls m on defined?'s answer; without its own parentheses
# defined? takes the whole expression
p defined?(NopeX).inspect
p defined?(String).to_s
p defined?(String) && 1
p defined?(String.nope).nil?
p(defined? String.new.size)
x = defined?( String ).upcase
p x
