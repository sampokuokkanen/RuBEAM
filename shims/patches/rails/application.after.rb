# Corundum: an application's executor and reloader are subclasses of
# ActiveSupport::Executor and ::Reloader, made for each application with
# `Class.new(…)` at run time, so the callbacks the app installs on them stay
# its own. Corundum's classes are compiled, and a class made at run time has
# no compiled methods or class-level state of its own. A process here runs one
# application, so the subclasses are named and compiled; initialize is Rails'
# with those two lines changed. A second application in the same process
# would share them, so it raises.
# (their superclasses first: Rails has them by autoload)
require "active_support/executor"
require "active_support/reloader"
# (and the initializers every application has, which Rails autoloads the first
# time `initialize!` asks for them: loaded by need here, they could come after
# the program's own call of `initialize!`, when a class further down the
# program needed them as it loaded)
require "rails/application/bootstrap"
require "rails/application/finisher"

module Rails
  class Application
    class Executor < ActiveSupport::Executor; end
    class Reloader < ActiveSupport::Reloader
      # (the :set_routes_reloader_hook initializer adds this at boot:
      # `app.reloader.singleton_class.attr_accessor :routes_reloader`)
      class << self
        attr_accessor :routes_reloader
      end
    end

    def initialize(initial_variable_values = {}, &block)
      super()
      @initialized       = false
      @reloaders         = ReloadersCollection.new
      @routes_reloader   = nil
      @app_env_config    = nil
      @ordered_railties  = nil
      @railties          = nil
      @key_generators    = {}
      @message_verifiers = nil
      @deprecators       = nil
      @ran_load_hooks    = false
      @revision          = nil
      @revision_initialized = false

      if Executor.instance_variable_get(:@__corundum_app)
        raise NotImplementedError, "a second Rails application in one process isn't supported under Corundum: " \
          "its executor and reloader would be the first one's (Rails::Application::Executor, ::Reloader)"
      end
      Executor.instance_variable_set(:@__corundum_app, true)

      @executor          = Executor
      @reloader          = Reloader
      @reloader.executor = @executor

      @autoloaders = Rails::Autoloaders.new

      # are these actually used?
      @initial_variable_values = initial_variable_values
      @block = block
    end
  end
end

# Corundum: once initialized, the application (a holder, see
# rails/railtie.after.rb) and every holder it reaches are published, so the
# processes that serve requests read the state the initializers built.
module Rails
  class Application
    def initialize!(group = :default) # :nodoc:
      raise "Application has been already initialized." if @initialized
      run_initializers(group, self)
      @initialized = true
      __native__(:Holder, :publish, self)
      self
    end
  end
end
