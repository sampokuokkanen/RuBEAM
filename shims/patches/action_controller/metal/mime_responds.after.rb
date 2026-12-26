# RuBEAM: `respond_to { |format| format.html { … } }` records each format in the
# collector the block is given, which respond_to then reads. Rails makes the
# methods `html`, `json` and so on as it boots, so a call of one isn't known to
# change the collector when it's compiled. As holders (see RuBEAM::Holder), the
# collectors are the same objects in the block and out of it, as in Ruby.
require "rubeam/holder"

module ActionController
  module MimeResponds
    class Collector
      include RuBEAM::Holder

      class VariantCollector
        include RuBEAM::Holder
      end
    end
  end
end
