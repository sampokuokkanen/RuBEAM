# frozen_string_literal: true

# RuBEAM: the registry of pools is RuBEAM.Native.Pool's (see
# ConnectionHandler); there is no per-owner manager object.
module ActiveRecord
  module ConnectionAdapters
    class PoolManager # :nodoc:
    end
  end
end
