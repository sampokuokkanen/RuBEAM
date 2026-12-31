module LLM
  class Store; end
  module Acts
    extend ActiveSupport::Concern
    class << self
      attr_accessor :store
    end
    class_methods do
      def acts_as_chat = "chat #{name}"
    end
  end
end
