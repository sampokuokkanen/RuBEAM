# RuBEAM: the engine is the gem's own: it requires it by its name while the program runs
require "aws-sdk-core/rpc_v2/cbor_engine"

module Aws
  module RpcV2
    class << self
      private

      def load_engine(name)
        raise LoadError, "cannot load such file -- #{name}" unless name == :cbor
        CborEngine
      end
    end
  end
end
