# Corundum: shared, changing state behind a handle (see Corundum::Holder): the
# joins being built count table names in the tracker they were all given. A
# scope's own joins count in it too: Rails hands them the tracker's Hash, here
# they get the tracker (see join_dependency/join_association.after.rb), and
# Relation#alias_tracker counts in it.
require "corundum/holder"

module ActiveRecord
  module Associations
    class AliasTracker
      include Corundum::Holder

      def __aliases=(counts)
        @aliases = counts
      end

      def __copy = AliasTracker.new(@table_alias_length, @aliases)
    end
  end

  class Relation
    def alias_tracker(joins = [], aliases = nil)
      shared = aliases if aliases.is_a?(Associations::AliasTracker)
      tracker = Associations::AliasTracker.create(model.connection_pool, table.name, joins, shared ? shared.aliases : aliases)
      return tracker unless shared

      shared.__aliases = tracker.aliases
      shared
    end
  end
end
