# A require with a condition of several `defined?`
class Here; end
module Also; end
require_relative "require_paths/guarded" if defined?(Here) && defined?(Also)
require_relative "require_paths/guarded_no" if defined?(Here) && defined?(Absent)
require_relative "require_paths/guarded_no" if defined?(Absent) || defined?(AbsentToo)
require_relative "require_paths/two" if defined?(Absent) || defined?(Also)
require_relative ENV["RUBEAM_TEST_NOT_SET"] == "true" ? "require_paths/guarded_no" : "require_paths/chosen"
p CHOSEN
p Guarded.on, Found::TWO, (defined?(Here) && defined?(Also)), (defined?(Here) && defined?(Absent))
if defined?(Here) && defined?(Absent)
  p 1
elsif defined?(Absent) || defined?(Also)
  p 2
end
puts "both" if defined?(Here) && Here.name == "Here"
puts "none" unless defined?(Here) && Here.name == "There"
if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("4.0")
  require_relative "require_paths/five"
else
  require_relative "require_paths/guarded_no"
end
p Found::FIVE
