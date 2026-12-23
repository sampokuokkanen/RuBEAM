# Corundum: what ReflectionExtension prepends to ActiveRecord::Reflection's
# singleton class at boot is in that module from the start (below). The
# extension is empty, so prepending it changes nothing.
# frozen_string_literal: true

module ActiveStorage
  module Reflection
    class HasAttachedReflection < ActiveRecord::Reflection::MacroReflection # :nodoc:
      def variant(name, transformations)
        named_variants[name] = NamedVariant.new(transformations)
      end

      def named_variants
        @named_variants ||= {}
      end
    end

    # Holds all the metadata about a has_one_attached attachment as it was
    # specified in the Active Record class.
    class HasOneAttachedReflection < HasAttachedReflection # :nodoc:
      def macro
        :has_one_attached
      end
    end

    # Holds all the metadata about a has_many_attached attachment as it was
    # specified in the Active Record class.
    class HasManyAttachedReflection < HasAttachedReflection # :nodoc:
      def macro
        :has_many_attached
      end
    end

    module ReflectionExtension # :nodoc:
    end

    module ActiveRecordExtensions
      extend ActiveSupport::Concern

      included do
        class_attribute :attachment_reflections, instance_writer: false, default: {}
      end

      module ClassMethods
        # Returns an array of reflection objects for all the attachments in the
        # class.
        def reflect_on_all_attachments
          attachment_reflections.values
        end

        # Returns the reflection object for the named `attachment`.
        #
        # ```
        # User.reflect_on_attachment(:avatar)
        # # => the avatar reflection
        # ```
        #
        def reflect_on_attachment(attachment)
          attachment_reflections[attachment.to_s]
        end
      end
    end
  end
end

module ActiveRecord
  module Reflection
    class << self
      def add_attachment_reflection(model, name, reflection)
        name = name.to_s

        ActiveSupport::ClassAttribute.update(model, :attachment_reflections) do |reflections|
          existing = reflections[name]
          next reflections if existing && existing.active_record < model

          reflections.merge(name => reflection)
        end
      end

      private
        def reflection_class_for(macro)
          case macro
          when :has_one_attached
            ActiveStorage::Reflection::HasOneAttachedReflection
          when :has_many_attached
            ActiveStorage::Reflection::HasManyAttachedReflection
          when :composed_of
            AggregateReflection
          when :has_many
            HasManyReflection
          when :has_one
            HasOneReflection
          when :belongs_to
            BelongsToReflection
          else
            raise "Unsupported Macro: #{macro}"
          end
        end
    end
  end
end
