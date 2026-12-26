# RuBEAM: a message's parts are added to and sorted through its body (see mail/message.after.rb)
require "rubeam/holder"

module Mail
  class Body
    include RuBEAM::Holder
  end
end
