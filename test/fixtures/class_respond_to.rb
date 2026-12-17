class Err < StandardError; end
module Mod; end
%i[=== == != name new allocate instance_methods ancestors superclass class_eval method_defined? hash inspect send is_a? < <= nope].each do |m|
  puts "#{m} #{Err.respond_to?(m)} #{Mod.respond_to?(m)} #{String.respond_to?(m)}"
end
p Err.is_a?(Module), Mod.is_a?(Class), 1.respond_to?(:+), "".respond_to?(:===), nil.respond_to?(:==), Err.new.respond_to?(:message)
p Mod.class, Err.class, Mod.is_a?(Module), Module === Err, Class === Mod, Err.new.is_a?(Module), Err.instance_of?(Class)
