# RuBEAM: the engine is the standard library's: the gem requires the one it finds, by its name, while
# the program runs
require "aws-sdk-core/json/json_engine"

module Aws
  module Json
    class << self
      private

      def load_engine(name)
        raise LoadError, "cannot load such file -- #{name}" unless name == :json
        JsonEngine
      end
    end
  end
end
