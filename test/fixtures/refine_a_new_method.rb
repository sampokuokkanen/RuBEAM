module Shout
  refine String do
    def shout = upcase + "!"
  end
end
using Shout
p "a".shout
