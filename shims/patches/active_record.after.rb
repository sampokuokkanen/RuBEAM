
# Corundum: ConnectionAdapters.resolve requires the adapter by a path computed
# at run time, and files load at compile time here. The SQLite adapter is
# loaded up front (when the sqlite3 gem is installed), so resolve finds its
# class defined and skips the require.
begin
  require "active_record/connection_adapters/sqlite3_adapter"
rescue LoadError
end
