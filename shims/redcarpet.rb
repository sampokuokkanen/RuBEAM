# redcarpet for RuBEAM: its parser is a C extension. (a placeholder: rendering raises)
module Redcarpet
  VERSION = "3.6.1"

  class Markdown
    attr_reader :renderer
    def initialize(renderer, extensions = {})
      @renderer = renderer.is_a?(Class) ? renderer.new : renderer
      @extensions = extensions
    end
    def render(text) = raise(NotImplementedError, "Redcarpet isn't supported under RuBEAM yet")
  end

  module Render
    class Base
      def initialize(options = {}) = @options = options
    end
    class HTML < Base; end
    class XHTML < HTML; end
    class Safe < HTML; end
  end
end
