# RuBEAM: the engine is REXML's: the gem requires the one it finds, by its name, while the program
# runs, and the Nokogiri here has no SAX parser
require "aws-sdk-core/xml/parser/rexml_engine"

module Aws
  module Xml
    class Parser
      class << self
        private

        def load_engine(name)
          raise LoadError, "cannot load such file -- #{name}" unless name == :rexml
          RexmlEngine
        end
      end
    end
  end
end
