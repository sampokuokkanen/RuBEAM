# RuBEAM: a model's settings are one object for all processes. In the gem each model has a class made for them, that
# `use` includes modules in. Here there's one class with what those modules add, by the modules in use.
#
# `use` includes a module in the model as well. The compiler does (RuBEAM.FriendlyId, for `friendly_id :title,
# use: :slugged`), so what's left is what the module's `setup` and `included` do.
module FriendlyId
  class Configuration
    include RuBEAM::Shared

    NEEDS = { "history" => "slugged", "scoped" => "slugged", "sequentially_slugged" => "slugged", "simple_i18n" => "slugged" }.freeze

    attr_writer :base, :slug_column, :slug_limit, :sequence_separator
    attr_reader :defaults, :modules
    attr_accessor :model_class, :dependent, :routes, :scope
    attr_accessor :slug_generator_class, :treat_numeric_as_conflict
    attr_accessor :reserved_words, :treat_reserved_as_conflict

    def initialize(model_class, values = nil)
      @base = nil
      @model_class = model_class
      @defaults = RuBEAM::SharedHash.new
      @modules = []
      self.routes = :friendly
      set values
    end

    def use(*modules)
      modules.to_a.flatten.compact.each { |object| __use(__name(object)) }
    end

    # (nil when it isn't, as `Model < TheModule` says)
    def uses?(mod) = @modules.include?(__name(mod)) || nil

    def finder_methods = uses?("history") ? FriendlyId::History::FinderMethods : FriendlyId::FinderMethods

    def query_field = uses?("slugged") ? slug_column : base.to_s

    def base(*value)
      if value.empty?
        @base
      else
        self.base = value.first
      end
    end

    # of FriendlyId::Slugged
    def sequence_separator = @sequence_separator || defaults[:sequence_separator]
    def slug_limit = @slug_limit || defaults[:slug_limit]

    def slug_column
      column = @slug_column || defaults[:slug_column]
      uses?("simple_i18n") ? "#{column}_#{I18n.locale.to_s.underscore}" : column
    end

    # of FriendlyId::History
    def dependent_value = dependent.nil? ? :destroy : dependent

    # of FriendlyId::Scoped
    def scope_columns = [@scope].flatten.map { |s| (__reflection_foreign_key(s) || s).to_s }

    private
      def set(values)
        values&.each { |name, value| public_send("#{name}=", value) }
      end

      # "history", of :history, "History" or FriendlyId::History
      def __name(object) = (Module === object ? object.name.delete_prefix("FriendlyId::") : object.to_s).underscore

      def __use(name)
        return if @modules.include?(name)
        if name == "finders"
          raise NotImplementedError, "#{@model_class}: `use: :finders` isn't supported by RuBEAM. Write #{@model_class}.friendly.find(…)"
        end
        __use(NEEDS[name]) if NEEDS[name]
        __check(name)
        @modules += [name]

        case name
        when "slugged"
          self.slug_generator_class ||= SlugGenerator
          defaults[:slug_column] ||= "slug"
          defaults[:sequence_separator] ||= "-"
          @model_class.before_validation :set_slug
          @model_class.before_save :set_slug
          @model_class.after_validation :unset_slug_if_invalid
        when "history"
          @model_class.after_save :create_slug
        when "reserved"
          @model_class.validates_exclusion_of :friendly_id, in: ->(record) { record.friendly_id_config.reserved_words || [] }
        end
      end

      def __check(name)
        return if name == "reserved"
        has = @model_class.instance_methods + @model_class.private_instance_methods
        found = { "slugged" => :set_slug, "history" => :create_slug, "scoped" => :serialized_scope,
                  "sequentially_slugged" => :slug_base_class, "simple_i18n" => :set_friendly_id }[name]
        return if found && has.include?(found)
        raise NotImplementedError, "#{@model_class}: FriendlyId's #{name} is used where the compiler didn't see it. " \
          "Name it in the model: `friendly_id :name, use: [:#{name}]` (a module of your own: include it in the model)"
      end

      def __reflection_foreign_key(scope)
        reflection = model_class.reflections[scope] || model_class.reflections[scope.to_s]
        reflection.try(:foreign_key)
      end
  end
end
