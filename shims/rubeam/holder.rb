# A class that includes this keeps its instance variables outside the object
# (see RuBEAM.Holder): copies share state, as Ruby's references do. For
# shims and patches of libraries whose objects are identities (a database
# connection, a transaction).
module RuBEAM
  module Holder
  end

  # Included as well: one that a class or a constant keeps is every thread's
  # (see RuBEAM.Kept)
  module Kept
  end
end
