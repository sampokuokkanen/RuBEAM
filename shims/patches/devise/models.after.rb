# RuBEAM: `class << mod; attr_accessor :available_configs; end` declares an accessor as the program
# runs, on a module it's given. Devise only reads it, so it's a method that returns the names.
module Devise
  module Models
    def self.config(mod, *accessors)
      mod.define_singleton_method(:available_configs) { accessors }

      accessors.each do |accessor|
        mod.class_eval <<-METHOD, __FILE__, __LINE__ + 1
          def #{accessor}
            if defined?(@#{accessor})
              @#{accessor}
            elsif superclass.respond_to?(:#{accessor})
              superclass.#{accessor}
            else
              Devise.#{accessor}
            end
          end

          def #{accessor}=(value)
            @#{accessor} = value
          end
        METHOD
      end
    end
  end
end
