# RuBEAM: has_and_belongs_to_many, whose destroy_associations Rails writes into a module made for each
# one: the model has a list of them instead, which destroy_associations goes through.
module ActiveRecord
  module Associations
    module ClassMethods
      def has_and_belongs_to_many(name, scope = nil, **options, &extension)
        habtm_reflection = ActiveRecord::Reflection::HasAndBelongsToManyReflection.new(name, scope, options, self)

        builder = Builder::HasAndBelongsToMany.new(name, self, options)

        join_model = builder.through_model

        middle_reflection = builder.middle_reflection(join_model)

        Builder::HasMany.define_callbacks(self, middle_reflection)
        middle_reflection.parent_reflection = habtm_reflection
        Reflection.add_reflection(self, middle_reflection.name, middle_reflection)

        self._habtm_associations = [[middle_reflection.name, name], *_habtm_associations].freeze

        hm_options = {}
        hm_options[:through] = middle_reflection.name
        hm_options[:source] = join_model.right_reflection.name

        [:before_add, :after_add, :before_remove, :after_remove, :autosave, :validate, :join_table, :class_name, :extend, :strict_loading, :deprecated].each do |k|
          hm_options[k] = options[k] if options.key?(k)
        end

        has_many name, scope, **hm_options, &extension
        reflection = _reflections[name]
        reflection.parent_reflection = habtm_reflection
        Reflection.add_reflection(self, name, reflection)
      end
    end
  end
end

module ActiveRecord
  class Base
    # [[:posts_tags, :tags], …], the last one declared first, as Rails' modules are called
    class_attribute :_habtm_associations, instance_accessor: false, instance_predicate: false, default: [].freeze
  end

  module Persistence
    private
      def destroy_associations
        self.class._habtm_associations.each do |middle, name|
          association(middle).delete_all(:delete_all)
          association(name).reset
        end
      end
  end
end
