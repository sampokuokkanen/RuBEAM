# frozen_string_literal: true

# Corundum: the sqlite3 gem closes connections inherited across fork(2); the
# BEAM doesn't fork, so there is nothing to track.
module SQLite3
  module ForkSafety
    class << self
      def hook!
      end

      def track(_database)
      end

      def discard
      end

      def suppress_warnings!
      end
    end
  end
end
