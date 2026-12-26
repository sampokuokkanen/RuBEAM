# A builder is an identity: the block given to `json.author do … end` writes to the
# same one, and `_scope` reads what it wrote. See RuBEAM::Holder.
require "rubeam/holder"

class Jbuilder
  include RuBEAM::Holder
end
