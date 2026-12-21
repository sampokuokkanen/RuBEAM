# Corundum: Rails prepends this module to Rack's parser at boot, from an
# initializer, unless `config.action_dispatch.allow_rack_multipart_encoding`;
# a class's ancestors are fixed when the program is compiled. So it is
# prepended here, and does what Rails' does only once `apply` has run.
require "rack/multipart"

module ActionDispatch
  module CoreExt
    module RackMultipartParser # :nodoc:
      def self.apply
        @applied = true
      end

      def self.applied? = @applied == true

      private def find_encoding(...)
        encoding = super
        return encoding unless RackMultipartParser.applied?

        case encoding
        when Encoding::UTF_8
          encoding
        when Encoding::US_ASCII
          Encoding::UTF_8 # Might as well tag ASCII as UTF-8 to avoid converstion issues.
        else
          Encoding::BINARY
        end
      end
    end
  end
end

Rack::Multipart::Parser.prepend(ActionDispatch::CoreExt::RackMultipartParser)
