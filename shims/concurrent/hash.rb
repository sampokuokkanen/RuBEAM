# concurrent-ruby's Concurrent::Hash: a thread-safe Hash in CRuby. Values here
# are never shared between processes, so it is Hash.
module Concurrent
  Hash = ::Hash
end
