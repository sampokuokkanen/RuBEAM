# Corundum: a logger's local level (`silence`, `log_at`) is this process's own:
# while one is set, which subscribers hear an event is worked out each time,
# not read from or kept for every process (Corundum::Native::Notify,
# active_support/notifications/fanout.after.rb).
module ActiveSupport
  module LoggerThreadSafeLevel
    alias_method :__rails_local_level=, :local_level=

    def local_level=(level)
      self.__rails_local_level = level
      __native__(:Notify, :local_set, local_level_key, !level.nil?)
    end
  end
end
