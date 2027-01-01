s = "aé1_ -日٣‿\u0301\u200d"
%w[Blank Cntrl Digit Graph Lower Print Punct Space Upper XDigit Word ASCII Any Hiragana Han L Lu Pc].each do |n|
  p [n, s.scan(Regexp.new("\\p{#{n}}")).size, s.scan(Regexp.new("\\P{#{n}}")).size, s.scan(Regexp.new("[\\p{#{n}}x]")).size, s.scan(Regexp.new("\\p{^#{n}}")).size]
rescue RegexpError => e
  puts "#{n}: #{e.message[0, 60]}"
end
p "\\p{Word}".match?(/\\p\{Word\}/), "ab-c"[/[^\p{Word}]/], "ab-c d"[/[\P{Word}&&[^-]]/], "é".match?(/\A\p{word}\z/i), "x1"[/(?!\p{Digit})\S/]
