
# corundum: `allocate` + `send(:initialize!, …)` mutates an object after it's
# built, which values can't do; `new` runs the same initialize! after its
# argument checks (cheap, and new!'s callers pass valid values)
module TZInfo
  class Timestamp
    class << self
      def new!(value, sub_second = 0, utc_offset = nil) = new(value, sub_second, utc_offset)
    end
  end
end
