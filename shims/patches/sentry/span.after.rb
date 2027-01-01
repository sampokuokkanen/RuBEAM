# RuBEAM: a span is the scope's, its transaction's and its caller's, and each changes it: its state is kept in the process
require "rubeam/holder"

module Sentry
  class Span
    include RuBEAM::Holder
  end
end
