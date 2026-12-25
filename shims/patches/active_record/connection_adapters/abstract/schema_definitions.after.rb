
# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
# `create_table { |t| t.string :name }` fills in the builder it's handed.
require "rubeam/holder"

module ActiveRecord
  module ConnectionAdapters
    class TableDefinition
      include RuBEAM::Holder
    end
    class AlterTable
      include RuBEAM::Holder
    end
  end
end
