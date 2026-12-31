# rubeam: `singleton_class.attr_accessor(name)` as the program runs, with names that are only known then:
# the same two methods, defined one by one. The options and the cookies, which every client has,
# are methods of HTTParty::ClassMethods (httparty.after.rb), and a class notes whether it takes its superclass'.
module HTTParty
  module ModuleInheritableAttributes
    module ClassMethods
      def mattr_inheritable(*args)
        @mattr_inheritable_attrs ||= [:mattr_inheritable_attrs]
        @mattr_inheritable_attrs += args

        args.each do |arg|
          if arg == :default_options || arg == :default_cookies
            @__inherits = false
            next
          end
          ivar = :"@#{arg}"
          define_singleton_method(arg) { instance_variable_get(ivar) }
          define_singleton_method(:"#{arg}=") { |value| instance_variable_set(ivar, value) }
        end

        @mattr_inheritable_attrs
      end

      def inherited(subclass)
        super
        subclass.instance_variable_set(:@__inherits, true)
        @mattr_inheritable_attrs.each do |inheritable_attribute|
          ivar = :"@#{inheritable_attribute}"
          subclass.instance_variable_set(ivar, instance_variable_get(ivar).clone)
          next if inheritable_attribute == :default_options || inheritable_attribute == :default_cookies

          if instance_variable_get(ivar).respond_to?(:merge)
            subclass.class_eval <<~RUBY, __FILE__, __LINE__ + 1
              def self.#{inheritable_attribute}
                duplicate = superclass.#{inheritable_attribute}.merge(#{ivar})
                #{ivar} = HTTParty::ModuleInheritableAttributes.hash_deep_dup(duplicate)
              end
            RUBY
          end
        end
      end
    end
  end
end
