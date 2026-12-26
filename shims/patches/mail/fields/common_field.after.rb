# RuBEAM: a field is changed through the header that holds it (see mail/field.after.rb)
require "rubeam/holder"

module Mail
  class CommonField
    include RuBEAM::Holder
  end
end
