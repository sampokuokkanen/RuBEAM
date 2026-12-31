# RuBEAM: a thread or a request clones the main hub, which another process made: it's published, with its
# client and settings, once Sentry.init is done, and again when the process that made it (the one that
# starts the program) sets something for everyone. A change through get_current_scope there is its own
module Sentry
  class << self
    alias_method :__init, :init
    alias_method :__configure_scope, :configure_scope

    def init(&block)
      result = __init(&block)
      __publish_main_hub
      result
    end

    def configure_scope(&block)
      result = __configure_scope(&block)
      __publish_main_hub
      result
    end

    def set_tags(*args) = initialized? ? __published(get_current_scope.set_tags(*args)) : nil
    def set_extras(*args) = initialized? ? __published(get_current_scope.set_extras(*args)) : nil
    def set_user(*args) = initialized? ? __published(get_current_scope.set_user(*args)) : nil
    def set_context(*args) = initialized? ? __published(get_current_scope.set_context(*args)) : nil
    def set_attributes(attributes) = initialized? ? __published(get_current_scope.set_attributes(attributes)) : nil

    def __published(result)
      __publish_main_hub
      result
    end

    def __publish_main_hub
      __native__(:Holder, :publish, @main_hub) if @main_hub && @main_hub.equal?(get_current_hub)
    end
  end
end
