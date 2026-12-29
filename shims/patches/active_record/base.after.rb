# RuBEAM: a record is an identity in Rails. Its associations keep their owner
# (`association(:author).writer(a)` sets the owner's author_id, `has_many`
# builds its scope from the owner's id), and a record's copy in an association
# must be the record. A holder keeps the record's state outside the value, so
# every copy is the record (see RuBEAM::Holder).
require "rubeam/holder"

module ActiveRecord
  class Base
    include RuBEAM::Holder
    include RuBEAM::Kept
  end
end
