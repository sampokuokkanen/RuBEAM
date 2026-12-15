# Corundum patch of loofah/metahelpers.rb (loofah 2.x).
#
# The original adds downcased members to each Set constant in place
# (`constant.add(member.downcase)` on the object const_get returned). With value
# semantics that would change a copy, so this writes the new set back instead.
module Loofah
  module MetaHelpers # :nodoc:
    class << self
      def add_downcased_set_members_to_all_set_constants(mojule)
        mojule.constants.each do |constant_sym|
          constant = mojule.const_get(constant_sym)
          next unless Set === constant

          mojule.const_set(constant_sym, constant | constant.map(&:downcase))
        end
      end
    end
  end
end
