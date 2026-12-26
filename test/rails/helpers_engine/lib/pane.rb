require "pane/engine"

module Pane
  module Titled
    def title_of(x) = "#{self.class.name}: #{x}"
  end
end
