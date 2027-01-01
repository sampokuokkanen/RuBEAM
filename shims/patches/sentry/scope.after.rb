# RuBEAM: a scope is changed where it's read (Sentry.set_user, get_current_scope.set_tags): its state is kept in the process
require "rubeam/holder"

module Sentry
  class Scope
    include RuBEAM::Holder
  end
end
