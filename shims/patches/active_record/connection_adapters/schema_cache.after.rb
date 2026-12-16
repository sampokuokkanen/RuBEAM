
# Corundum: shared, changing state behind a handle (see Corundum::Holder).
require "corundum/holder"

module ActiveRecord
  module ConnectionAdapters
    class SchemaReflection
      include Corundum::Holder
    end
    class SchemaCache
      include Corundum::Holder
    end
  end
end
