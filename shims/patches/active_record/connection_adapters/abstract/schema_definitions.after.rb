
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
# `create_table { |t| t.string :name }` fills in the builder it's handed.
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class TableDefinition
      include Corundum::Holder
    end
    class AlterTable
      include Corundum::Holder
    end
  end
end
