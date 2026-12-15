# Corundum patch, appended to loofah/concerns.rb (loofah 2.x).
#
# Loofah's documents register "decorators" (`decorators(Nokogiri::XML::Node) <<
# ScrubBehavior::Node`), and Nokogiri `extend`s every node it hands out with
# them. Objects have no singleton classes in Corundum, so the scrub behaviour is
# included into the node classes statically: every node has `scrub!` (Loofah
# documents or not), which is all the decorators were for.
module Nokogiri
  module XML
    class Node
      include Loofah::ScrubBehavior::Node
    end

    class NodeSet
      include Loofah::ScrubBehavior::NodeSet
    end
  end
end
