# RuBEAM: what `mail { |format| format.text { … } }` records is in the collector
# the block is given, which `mail` then reads: one object, as for respond_to
# (shims/patches/action_controller/metal/mime_responds.after.rb).
require "rubeam/holder"

module ActionMailer
  class Collector
    include RuBEAM::Holder
  end
end
