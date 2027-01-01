module LLM; end
require_relative "llm/railtie" if defined?(Rails::Railtie)

module LLM
  module Boxed
    def boxed = "boxed #{self.class.name}"
  end
  module Loud
    def name = super.upcase
  end
  module Shelf; end
  class Box
    def name = "box"
  end
  class Shop
    include Shelf
  end
end
