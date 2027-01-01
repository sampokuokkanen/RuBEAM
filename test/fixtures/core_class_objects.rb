# what every class answers, asked of those that take names of their own first
[File, Dir, Math, IO, Comparable, Process, String].each do |c|
  puts "#{c}: #{c.is_a?(Module)} #{c.is_a?(Class)} #{c.kind_of?(Class)} #{c.instance_of?(Class)} #{c.instance_of?(Module)} " \
       "#{c.nil?} #{c == c} #{c != c} #{c.equal?(File)} #{c.eql?(Dir)} #{c.itself} #{c.class} #{(c < Object).inspect} " \
       "#{c.respond_to?(:is_a?)} #{c.const_defined?(:Nothing)} #{c.then { |k| k.name }}"
end
class Upload < File; end
p Upload.is_a?(Class), Upload < File, Math.sqrt(4), File.join("a", "b")
begin
  File.nothing
rescue NoMethodError => e
  puts e.message
end
