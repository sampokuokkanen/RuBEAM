# RuBEAM: the middleware and the adapter all change the one response (`env.response.finish(env)`,
# `on_complete`): a holder, so that they do here too.
require "rubeam/holder"

module Faraday
  class Response
    include RuBEAM::Holder
  end
end
