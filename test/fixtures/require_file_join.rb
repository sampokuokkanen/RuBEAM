# A file required by a path put together from __FILE__, as gems older than require_relative do
require File.join(File.expand_path(File.dirname(__FILE__)), "require_paths", "one")
require File.expand_path("require_paths/two", __dir__)
require File.expand_path("../require_paths/three", File.expand_path(__FILE__))
require File.expand_path(File.dirname(__FILE__)) + "/require_paths/four"
begin
  require File.join(File.expand_path(__dir__), "require_paths", "none")
rescue LoadError => e
  puts e.message.sub(File.expand_path(__dir__), "DIR")
end
%w(five six).each { |f| require File.expand_path("../require_paths/#{f}", __FILE__) }
p Found::FIVE, Found::SIX
p Found::ONE, Found::TWO, Found::THREE, Found::FOUR
