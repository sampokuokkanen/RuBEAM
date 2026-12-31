# RuBEAM: Sentry.init prepends this at run time, when classes are compiled already: prepended here.
# (Without a Sentry, or with one that has :http off, its `request` is Net::HTTP's own)
Net::HTTP.prepend(Sentry::Net::HTTP)
Sentry.register_patch(:http) { }

# (the module asks for `self.class::BREADCRUMB_CATEGORY`: a prepended module's constants aren't the class's here)
class Net::HTTP
  OP_NAME = Sentry::Net::HTTP::OP_NAME
  SPAN_ORIGIN = Sentry::Net::HTTP::SPAN_ORIGIN
  BREADCRUMB_CATEGORY = Sentry::Net::HTTP::BREADCRUMB_CATEGORY
end

module Sentry
  module Net
    module HTTP
      private

      def from_sentry_sdk?
        return true unless Sentry.configuration.enabled_patches.include?(:http)
        dsn = Sentry.configuration.dsn
        dsn && dsn.host == self.address
      end
    end
  end
end
