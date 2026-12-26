require "rails/engine"

module Pane
  class Engine < Rails::Engine
    isolate_namespace Pane

    # (as turbo-rails has it: modules found by their files' names)
    initializer "pane.helpers", before: :load_config_initializers do
      ActiveSupport.on_load(:action_controller_base) do
        send :include, Pane::Titled
        helper Pane::Engine.helpers
      end
    end

    # (as jbuilder has it)
    initializer "pane.modules" do
      module ::Pane
        module Late
          def self.word = "defined in an initializer"
        end
      end
    end
  end
end
