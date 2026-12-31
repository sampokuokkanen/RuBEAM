# RuBEAM: apply! prepends these while the program runs, when classes are compiled already
module Net
  class HTTPGenericRequest
    prepend Seahorse::Client::NetHttp::Patches::RequestPatches
  end
end

module Seahorse
  module Client
    module NetHttp
      module Patches
        def self.apply! = nil
      end
    end
  end
end
