# A library that wraps another's methods, and forgets that one is called from outside
class Connection
  def open = "open"
  def close = "close"
  ActiveSupport.run_load_hooks(:connection, self)
end

module Tracing
  module Wrapped
    private
      def open = "traced #{super}"
      def close = "traced #{super}"
  end

  class Railtie < Rails::Railtie
    initializer "tracing.connection" do
      ActiveSupport.on_load(:connection) do
        prepend Tracing::Wrapped
      end
    end
  end
end
