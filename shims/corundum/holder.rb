# A class that includes this keeps its instance variables outside the object
# (see Corundum.Holder): copies share state, as Ruby's references do. For
# shims and patches of libraries whose objects are identities (a database
# connection, a transaction).
module Corundum
  module Holder
  end
end
