# Replacing a class's own methods as it loads isn't possible here (its objects
# call the compiled ones). The writers that note a change are written out, in the
# patches of the two classes that ask for it (entry, central_directory).
module Zip
  module Dirtyable
    module ClassMethods
      def mark_dirty(*symbols) = nil
    end
  end
end
