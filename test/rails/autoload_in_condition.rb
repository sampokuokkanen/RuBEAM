require "active_support"
require "active_support/dependencies/autoload"
Name = Struct.new(:name) { def test? = name == "test" }
module Env
  class << self
    def env = @env ||= Name.new("test")
  end
end
module Kit
  extend ActiveSupport::Autoload
  autoload :Base
  if defined?(Env.env) && Env.env.test?
    autoload :Helpers
    autoload :Cases
  end
  unless Env.env.test?
    autoload :Other
  else
    autoload :Cases
  end
end
p Kit::Base.new.hi, Kit::Helpers.hi
p Kit::Cases.new.class, defined?(Kit::Helpers)
