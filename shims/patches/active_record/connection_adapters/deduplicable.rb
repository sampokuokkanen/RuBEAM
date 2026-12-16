# frozen_string_literal: true

# Corundum: the registry exists so that equal column metadata is one object in
# memory. Objects are values here, so there's nothing to share.
module ActiveRecord
  module ConnectionAdapters # :nodoc:
    module Deduplicable
      extend ActiveSupport::Concern

      def deduplicate = self
      def -@ = self

      private
        def deduplicated = self
    end
  end
end
