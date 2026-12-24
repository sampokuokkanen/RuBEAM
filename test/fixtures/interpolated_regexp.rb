# Quotes, braces and slashes of a regexp inside an interpolation
s = "it's 'x' and 'y'"
puts "a #{s.gsub(/'[^']*'/, "<q>")} b"
puts "c #{s.count("'") / 2} d #{4 / 2} #{s.sub(/"/, "") == s}"
puts "e #{s =~ /}/ ? 1 : 2} f #{[1, 2].map { |x| x / 1 }.join("/")}"
puts "g #{"a/b" =~ /[\/}]/} #{s.size / 1}/#{s.scan(/\w\/|x/).inspect}"
