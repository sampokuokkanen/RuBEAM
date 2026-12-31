# RuBEAM: `disabled_warnings.concat(keys).tap(&:flatten!).uniq!` changes the list a reader returned, a copy here.
module Hashie
  module Extensions
    module KeyConflictWarning
      def disable_warnings(*method_keys)
        raise CannotDisableMashWarnings if self == Hashie::Mash

        @disabled_warnings = method_keys.any? ? (disabled_warnings + method_keys).flatten.uniq : []
        @disable_warnings = true
      end
    end
  end
end
