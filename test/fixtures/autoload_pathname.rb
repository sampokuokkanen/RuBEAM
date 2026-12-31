# An autoload whose path is made with Pathname
require "pathname"
module Lazy
  path = Pathname.new(File.expand_path(__FILE__)).sub_ext("").parent
  autoload :Later, path.join("require_paths/later")
  class Deep
    autoload :Down, Pathname.new(__dir__).join("require_paths", "deep_later")
  end
end
p Lazy::Later.on, Lazy::Deep::Down.on
