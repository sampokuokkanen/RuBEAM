module Guarded
  BEFORE = 1
end

return if defined?(Guarded::NOTHING)
return unless defined?(Nowhere::Server)

module Guarded
  AFTER = Nowhere::Server
end
