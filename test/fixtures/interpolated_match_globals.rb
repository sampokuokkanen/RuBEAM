# $` and $' in an interpolation aren't the start of a string
if "a-b" =~ /-/
  puts "#{$`}|#{$~[0]}|#{$'.upcase}"
end
