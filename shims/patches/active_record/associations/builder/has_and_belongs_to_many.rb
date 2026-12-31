# frozen_string_literal: true

# RuBEAM: Rails master's has_and_belongs_to_many.rb with a join model that's compiled (see below).

module ActiveRecord::Associations::Builder # :nodoc:
  class HasAndBelongsToMany # :nodoc:
    attr_reader :lhs_model, :association_name, :options

    def initialize(association_name, lhs_model, options)
      @association_name = association_name
      @lhs_model = lhs_model
      @options = options
    end

    # RuBEAM: the join model, an anonymous class in Rails, is written into the model's
    # body when it's compiled (RuBEAM.AssociationMethods)
    module JoinModel
      attr_accessor :left_model, :habtm, :right_reflection

      # (as Rails names it, in the log's "HABTM_Tags Load")
      def name = "HABTM_#{habtm.association_name.to_s.camelize}"

      # (when it's first asked for: the class on the other side may not be loaded before)
      def table_name = @table_name ||= habtm.join_table_name

      def compute_type(class_name) = left_model.compute_type(class_name)

      def add_right_association(name, options)
        rhs_name = name.to_s.singularize.to_sym
        belongs_to rhs_name, required: false, **options
        self.right_reflection = _reflect_on_association(rhs_name)
      end

      def connection_pool = left_model.connection_pool
    end

    def through_model
      join_model = lhs_model.const_get(constant, false) if lhs_model.const_defined?(constant, false)
      unless join_model
        raise NotImplementedError, "has_and_belongs_to_many :#{association_name} isn't in the body of class #{lhs_model.name}: " \
          "RuBEAM makes the join table's model when it compiles that. Write it there (not in a concern, a loop or a block)"
      end

      join_model.habtm = self
      join_model.left_model = lhs_model
      join_model.add_right_association association_name, belongs_to_options(options)
      join_model
    end

    def join_table_name = table_name

    def middle_reflection(join_model)
      middle_name = [lhs_model.name.downcase.pluralize,
                     association_name.to_s].sort.join("_").gsub("::", "_").to_sym
      middle_options = middle_options join_model

      HasMany.create_reflection(lhs_model,
                                middle_name,
                                nil,
                                middle_options)
    end

    private
      # (as RuBEAM.AssociationMethods writes it: no acronyms)
      def constant = "HABTM_#{association_name.to_s.split("_").map { |w| w[0].upcase + w[1..] }.join}"

      def middle_options(join_model)
        middle_options = {}
        middle_options[:class_name] = "#{lhs_model.name}::#{constant}"
        if options.key? :foreign_key
          middle_options[:foreign_key] = options[:foreign_key]
        end
        middle_options
      end

      def table_name
        if options[:join_table]
          options[:join_table].to_s
        else
          class_name = options.fetch(:class_name) {
            association_name.to_s.camelize.singularize
          }
          klass = lhs_model.send(:compute_type, class_name.to_s)
          [lhs_model.table_name, klass.table_name].sort.join("\0").gsub(/^(.*[._])(.+)\0\1(.+)/, '\1\2_\3').tr("\0", "_")
        end
      end

      def belongs_to_options(options)
        rhs_options = {}

        if options.key? :class_name
          rhs_options[:foreign_key] = options[:class_name].to_s.foreign_key
          rhs_options[:class_name] = options[:class_name]
        end

        if options.key? :association_foreign_key
          rhs_options[:foreign_key] = options[:association_foreign_key]
        end

        rhs_options
      end
  end
end
