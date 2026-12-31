require_relative "app/early"
require_relative "app/hooks"

module App
  extend Hooks
end

autoload :Words, "autoload_defined/app/words"
require_relative "app/words"
