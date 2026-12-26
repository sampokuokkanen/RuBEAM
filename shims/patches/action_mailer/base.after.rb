# RuBEAM: a mailer is one object for the action, the blocks it runs in, the
# callbacks and the views, as a controller is: `mail` and what callbacks set must
# show in it afterwards (see RuBEAM::Holder).
require "rubeam/holder"

module ActionMailer
  class Base
    include RuBEAM::Holder
  end
end
