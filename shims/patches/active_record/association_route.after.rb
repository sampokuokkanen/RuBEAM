# RuBEAM: the value of an association's one key is given to its statement by name, which the native binds
# (RuBEAM.Native.Record.bind). With more to bind (a composite key, constraints) each column is asked of the owner.
module ActiveRecord
  class AssociationRoute
    def __one_key? = @constraint_pairs.empty? && @reference_pairs.size == 1 # :nodoc:
  end
end
