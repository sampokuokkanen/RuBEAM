# RuBEAM: `class << mod; attr_accessor :available_configs; end` declares an accessor as the program
# runs, on a module it's given. Devise only reads it, so it's a method that returns the names.
#
# A module's file is loaded when something names the module: `devise :confirmable` in a model does
# (RuBEAM.Devise). Devise.add_module declares the same autoloads, by computed names.
module Devise
  module Models
    autoload :DatabaseAuthenticatable, "devise/models/database_authenticatable"
    autoload :Rememberable, "devise/models/rememberable"
    autoload :Omniauthable, "devise/models/omniauthable"
    autoload :Recoverable, "devise/models/recoverable"
    autoload :Registerable, "devise/models/registerable"
    autoload :Validatable, "devise/models/validatable"
    autoload :Confirmable, "devise/models/confirmable"
    autoload :Lockable, "devise/models/lockable"
    autoload :Timeoutable, "devise/models/timeoutable"
    autoload :Trackable, "devise/models/trackable"

    def self.autoload(name, path)
      return if path.start_with?("devise/models/")
      raise NotImplementedError, "Devise.add_module(…, model: #{path.inspect}): require the file and include the module in the model by name"
    end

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
