# RuBEAM: the reloader's file watcher runs a block that changes the reloader
# (`@load_state = :loading`), after the method that made the block returned: one
# object, shared by its copies.
module Rails
  class Application
    class RoutesReloader
      include RuBEAM::Holder
    end
  end
end
