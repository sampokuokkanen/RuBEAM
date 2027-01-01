# RuBEAM: the gem extends each response with the paging methods as it comes. An object that's
# extended changes to a class made for it when compiling, and which classes come here can't be
# seen, so there was one for every class of the program (over 2,000). Only responses do: they
# have the methods from the start.
require "seahorse/client/response"

module Seahorse
  module Client
    class Response
      prepend Aws::PageableResponse::Extension
    end
  end
end

module Aws
  module PageableResponse
    def self.apply(base)
      base.instance_variable_set(:@last_page, nil)
      base.instance_variable_set(:@more_results, nil)
      base
    end
  end
end
