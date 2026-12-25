# kind.rb is required by late.rb, but params.rb needs it before that: Ruby
# autoloads it there, and the require finds it loaded
module Shelf
  autoload :Kind, "load_order/kind"
  autoload :Params, "load_order/params"
end
require_relative "load_order/early"
require_relative "load_order/late"
p Early::DEFAULT, Late::KINDS
