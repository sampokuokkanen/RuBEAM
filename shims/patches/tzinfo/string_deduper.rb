# frozen_string_literal: true

# Corundum: tzinfo 2.0.6's string_deduper.rb (MIT). It interns strings by object
# identity to save memory in CRuby; strings here are immutable BEAM binaries
# (shared by reference already), so deduplication is the identity function.
module TZInfo
  class StringDeduper #:nodoc:
    def self.global = @global ||= new
    def dedupe(string) = string
  end

  class ConcurrentStringDeduper < StringDeduper #:nodoc:
  end
end
