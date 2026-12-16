
# Corundum: equal regexps are one value already.
module ActionDispatch
  module Journey
    module Path
      class Pattern
        def self.dedup_regexp(regexp) = regexp
      end
    end
  end
end
