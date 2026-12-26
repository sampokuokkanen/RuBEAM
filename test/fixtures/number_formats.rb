# formats of Infinity, NaN and what isn't a number; Float has no chr
def t(f, v)
  puts "#{f} #{(f % [v]).inspect}"
rescue => e
  puts "#{f} #{e.class}: #{e.message}"
end
i = Float::INFINITY
["%f", "%.2f", "%8.1f|", "%-8f|", "%+f", "%08f", "%e", "%g", "%10g|", "% f", "%d", "%s"].each { |f| [i, -i, Float::NAN].each { |v| t(f, v) } }
[nil, "x", "1.5", [], 2].each { |v| t("%f", v) }
begin
  65.5.chr
rescue NoMethodError => e
  puts e.message
end
def t2
  p yield
rescue => e
  puts "#{e.class}: #{e.message}"
end
[Float::INFINITY, -Float::INFINITY, Float::NAN, [], {}, nil, :a, "x", Object, true, 1.9, (1..2)].each { |v| t2 { Integer(v) }; t2 { Float(v) } }
t2 { Integer([], exception: false) }
t2 { Float({}, exception: false) }
t2 { Integer(Float::NAN, exception: false) }
