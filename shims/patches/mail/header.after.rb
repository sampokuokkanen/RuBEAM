# RuBEAM: a message's header is changed through it (see mail/message.after.rb)
require "rubeam/holder"

module Mail
  class Header
    include RuBEAM::Holder
  end
end
