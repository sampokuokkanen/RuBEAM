# Corundum: shared, changing state behind a handle (see Corundum::Holder). A
# record keeps its association in a Hash and then changes it: `comment.post =
# Post.new` puts the target in the association, which saving the comment has to
# find there.
require "corundum/holder"

module ActiveRecord
  module Associations
    class Association
      include Corundum::Holder
    end
  end
end
