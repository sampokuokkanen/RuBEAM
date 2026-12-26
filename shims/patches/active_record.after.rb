
# RuBEAM: ConnectionAdapters.resolve requires the adapter by a path computed
# at run time, and files load at compile time here. The SQLite adapter is
# loaded up front (when the sqlite3 gem is installed), so resolve finds its
# class defined and skips the require.
begin
  require "active_record/connection_adapters/sqlite3_adapter"
rescue LoadError
end

# A query run by a pool's thread fills in an object that the caller reads: here
# the thread would fill in a copy. Without an executor, `load_async` runs its
# query when it's called.
module ActiveRecord
  def self.async_query_executor=(executor)
    return if executor.nil?
    raise NotImplementedError, "config.active_record.async_query_executor = #{executor.inspect} isn't supported by RuBEAM: queries run in the process that needs them. Leave it out"
  end
end
