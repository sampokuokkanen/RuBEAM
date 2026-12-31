# RuBEAM: `config.i18n.fallbacks = true` (in every new application's
# production.rb) includes I18n::Backend::Fallbacks in the backend's class at
# boot. A class's modules are fixed when it's compiled, and only applications
# that ask for fallbacks may have this one: the backend becomes one of a class
# that has it, with the translations stored so far.
require "i18n/backend/fallbacks"

module I18n
  module Backend
    class SimpleWithFallbacks < Simple
      include I18n::Backend::Fallbacks

      def self.from(backend)
        copy = new
        # (those of a copy: what a backend has worked out without fallbacks isn't this one's)
        given = backend.dup
        given.instance_variables.each { |name| copy.instance_variable_set(name, given.instance_variable_get(name)) }
        copy.__new_version if copy.respond_to?(:__new_version)
        copy
      end
    end
  end
end

module I18n
  class Railtie
    def self.include_fallbacks_module
      backend = I18n.backend
      return if backend.class.include?(I18n::Backend::Fallbacks)

      if backend.instance_of?(I18n::Backend::Simple)
        I18n.backend = I18n::Backend::SimpleWithFallbacks.from(backend)
      else
        raise NotImplementedError, "config.i18n.fallbacks with a backend of your own (#{backend.class}): write `include I18n::Backend::Fallbacks` in its class"
      end
    end
  end
end

# Rails goes through config.i18n and, at railties_load_path, adds those files
# (the application's config/locales) to the load_path it comes to later in the
# same loop. The loop has its own copy here, so they're added before it.
module I18n
  class Railtie
    class << self
      alias_method :initialize_i18n_settings, :initialize_i18n

      def initialize_i18n(app)
        return if @i18n_inited

        files = (app.config.i18n.railties_load_path || []).flat_map(&:expanded_files)
        app.config.i18n.load_path = files + app.config.i18n.load_path
        initialize_i18n_settings(app)
      end
    end
  end
end
