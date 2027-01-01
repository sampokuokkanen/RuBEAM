if defined?(Rails::Railtie)
  module LLM
    class Railtie < Rails::Railtie
      initializer "llm.helpers" do
        ActiveSupport.on_load :action_view do
          require_relative "chat_helper"
          include LLM::ChatHelper
        end
      end
      initializer "llm.boxes", after: :initialize do
        LLM::Box.include(LLM::Boxed)
        LLM::Box.prepend LLM::Loud
        LLM::Shelf.include(LLM::Boxed)
      end
      initializer "llm.controller" do
        ActiveSupport.on_load :action_controller_base do
          require_relative "acts"
          ::ActionController::Base.include LLM::Acts
          LLM::Acts.store ||= LLM::Store
        end
      end
    end
  end
end
