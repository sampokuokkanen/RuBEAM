# frozen_string_literal: true

module ActiveModel
  module Validations
    class AcceptanceValidator < EachValidator # :nodoc:
      def initialize(options)
        super({ allow_nil: true, accept: ["1", true] }.merge!(options))
        setup!(options[:class])
      end

      def validate_each(record, attribute, value)
        unless acceptable_option?(value)
          record.errors.add(attribute, :accepted, **options.except(:accept, :allow_nil))
        end
      end

      private
        # Corundum: the accessors are defined when the validator is set up
        # (CRuby defines them lazily through a Module subclass's method_missing)
        def setup!(klass)
          names = attributes.map(&:to_s)
          readers = names.reject { |name| klass.method_defined?(name) }
          writers = names.reject { |name| klass.method_defined?("#{name}=") }
          src = readers.map { |name| "def #{name}; @#{name}; end" } +
            writers.map { |name| "def #{name}=(value); @#{name} = value; end" }
          klass.class_eval(src.join("\n"), __FILE__, __LINE__) unless src.empty?
        end

        def acceptable_option?(value)
          Array(options[:accept]).include?(value)
        end
    end

    module HelperMethods
      # Encapsulates the pattern of wanting to validate the acceptance of a
      # terms of service check box (or similar agreement).
      #
      # ```
      # class Person < ActiveRecord::Base
      #   validates_acceptance_of :terms_of_service
      #   validates_acceptance_of :eula, message: 'must be abided'
      # end
      # ```
      #
      # If the database column does not exist, the `terms_of_service` attribute
      # is entirely virtual. This check is performed only if `terms_of_service`
      # is not `nil`.
      #
      # Configuration options:
      #
      # * `:message` - A custom error message (default is: "must be
      #   accepted").
      # * `:accept` - Specifies a value that is considered accepted.
      #   Also accepts an array of possible values. The default value is
      #   an array ["1", true], which makes it easy to relate to an HTML
      #   checkbox. This should be set to, or include, `true` if you are validating
      #   a database column, since the attribute is typecast from "1" to `true`
      #   before validation.
      #
      # There is also a list of default options supported by every validator:
      # `:if`, `:unless`, `:on`, `:except_on`, `:allow_nil`, `:allow_blank`, and `:strict`.
      # See ActiveModel::Validations::ClassMethods#validates for more information.
      def validates_acceptance_of(*attr_names)
        validates_with AcceptanceValidator, _merge_attributes(attr_names)
      end
    end
  end
end
