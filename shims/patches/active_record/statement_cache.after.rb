# Corundum: shared, changing state behind a handle (see Corundum::Holder).
# Without prepared statements, a StatementCache is compiled into this collector
# (connection.cacheable_query), and the visitors append to one collector,
# whether or not they use what `<<` returns: as a value, the parts each
# visitor method added were lost ("SELECT  FROM \"posts\" ORDER BY ").
require "corundum/holder"

module ActiveRecord
  class StatementCache
    class PartialQueryCollector
      include Corundum::Holder
    end
  end
end
