# RuBEAM: the scope's breadcrumbs, added to through the scope: the state is kept in the process
require "rubeam/holder"

module Sentry
  class BreadcrumbBuffer
    include RuBEAM::Holder
  end
end
