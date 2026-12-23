# Corundum: debug mode inside `with_debug` is this process's own: while it
# lasts, which subscribers hear an event is worked out each time, not read from
# or kept for every process (Corundum::Native::Notify,
# active_support/notifications/fanout.after.rb).
module ActiveSupport
  class EventReporter
    alias_method :__rails_with_debug, :with_debug

    def with_debug(&block)
      __native__(:Notify, :local, :with_debug, true)
      begin
        __rails_with_debug(&block)
      ensure
        __native__(:Notify, :local, :with_debug, false)
      end
    end
  end
end
