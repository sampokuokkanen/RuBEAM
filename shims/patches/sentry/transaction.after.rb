# RuBEAM: a transaction's spans, added to through the transaction: the state is kept in the process (as a span's)
require "rubeam/holder"

module Sentry
  class Transaction < Span
    class SpanRecorder
      include RuBEAM::Holder
    end
  end
end
