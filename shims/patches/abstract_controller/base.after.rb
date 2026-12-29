# RuBEAM: a subclass's options read the superclass's as they are when read,
# not as they were when the subclass was made (see InheritableOptions in
# shims/patches/active_support/ordered_options.after.rb).
module AbstractController
  class Base
    class << self
      def inherited(klass) # :nodoc:
        unless klass.instance_variable_defined?(:@abstract)
          klass.instance_variable_set(:@abstract, false)
        end
        klass.config = ActiveSupport::InheritableOptions.new(config, self)
        super
      end
    end
  end
end

# RuBEAM: the kept path is asked for first. Rails asks `anonymous?` first,
# 0.4 us here; an anonymous class never keeps one.
module AbstractController
  class Base
    class << self
      def controller_path
        found = @controller_path
        return found if found

        @controller_path = name.delete_suffix("Controller").underscore.freeze unless anonymous?
      end
    end
  end
end

# RuBEAM: asked before every action. `include?` is a method of some of Rails' classes too,
# so on a name of unknown class it's looked up at each call (0.6 us -> 0.35 for the action
# with its method).
module AbstractController
  class Base
    class << self
      # (the class's name, for the events of each action: only a method can change it)
      def __kept_name # :nodoc:
        kept = __native__(:Facts, :get, :class_name, self, :methods)
        return kept unless :__missing__ == kept

        __native__(:Facts, :keep, :class_name, self, name, :methods)
      end
    end

    private
      def _valid_action_name?(action_name)
        __native__(:View, :no_slash, action_name.to_s)
      end
  end
end
