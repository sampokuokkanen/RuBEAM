# RuBEAM: the current attributes of a request are one object, which a class
# method reaches (`Current.user = user`) and its own methods change: a holder
# (see RuBEAM::Holder), kept with the process's execution context. The methods
# `attribute` makes are compiled from the names in the class's body
# (RuBEAM.Lower), so here it only keeps the defaults.
require "rubeam/holder"

module ActiveSupport
  class CurrentAttributes
    include RuBEAM::Holder

    class << self
      def instance
        current_instances[current_instances_key] || ExecutionContext.add_current_attributes(current_instances_key, new)
      end

      def attribute(*names, default: (no_default = true))
        names = names.map(&:to_sym)

        invalid_attribute_names = names & INVALID_ATTRIBUTE_NAMES
        if invalid_attribute_names.any?
          raise ArgumentError, "Restricted attribute names: #{invalid_attribute_names.join(", ")}"
        end

        unknown = names.reject { |name| method_defined?(name) }
        if unknown.any?
          raise NotImplementedError, "attributes with names made at run time (#{unknown.join(", ")}) aren't supported by RuBEAM: " \
            "write them in the body of #{self}, as `attribute :#{unknown.first}`"
        end

        self.defaults = no_default ? defaults.except(*names) : defaults.merge(names.index_with { default })
      end

      def clear_all # :nodoc:
        current_instances.each_value(&:reset)
        ExecutionContext.clear_current_attributes
      end
    end
  end

  module ExecutionContext # :nodoc:
    class << self
      def add_current_attributes(key, instance)
        rec = record
        rec.current_attributes_instances = rec.current_attributes_instances.merge(key => instance)
        save(rec)
        instance
      end

      def clear_current_attributes
        rec = record
        rec.current_attributes_instances = {}
        save(rec)
      end
    end
  end
end
