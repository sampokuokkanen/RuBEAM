# What a pipeline's block is given, and the futures it returns, which get their
# values once the block is over: identities (see RuBEAM::Holder).
require "rubeam/holder"

class Redis
  class PipelinedConnection
    include RuBEAM::Holder

    attr_reader :futures

    # As in the gem, where the transaction adds to this pipeline's own list
    def multi
      transaction = MultiConnection.new(@pipeline, @futures, client: @client, exception: @exception)
      send_command([:multi])
      transaction.__futures = @futures
      size = @futures.size
      yield transaction
      @futures = transaction.futures
      multi_future = MultiFuture.new(@futures[size..-1])
      @pipeline.call_v([:exec]) do |result|
        multi_future._set(result)
      end
      @futures << multi_future
      multi_future
    end

    def __futures=(list)
      @futures = list
    end
  end

  class Future
    include RuBEAM::Holder
  end
end
