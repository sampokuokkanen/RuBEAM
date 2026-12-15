
# corundum: ActiveSupport's to_xml hands the builder around in an options hash
# and keeps writing through each copy (`options[:builder].tag!(...)`), which
# relies on every copy sharing one output String and indent level. Here both
# live in cells (Corundum's identity slots), so every copy of a builder writes
# to the same output.
module Builder
  class XmlBase
    def _indent
      return if @indent == 0 || __native__(:Cell, :get, @__level) == 0
      text!(" " * (__native__(:Cell, :get, @__level) * @indent))
    end

    def _nested_structures(block)
      __native__(:Cell, :add, @__level, 1)
      block.call(self)
    ensure
      __native__(:Cell, :add, @__level, -1)
    end
  end

  class XmlMarkup
    class Target
      def initialize(id) = (@id = id)
      def <<(s)
        __native__(:Cell, :append, @id, s.to_s)
        self
      end
      def to_s = __native__(:Cell, :get, @id)
      def to_str = to_s
    end

    def initialize(options = {})
      indent = options[:indent] || 0
      margin = options[:margin] || 0
      @quote = (options[:quote] == :single) ? "'" : '"'
      @explicit_nil_handling = options[:explicit_nil_handling]
      super(indent, margin)
      @__level = __native__(:Cell, :new, margin)
      if options[:target]
        @target = options[:target]
      else
        @__buf = __native__(:Cell, :new, +"")
        @target = Target.new(@__buf)
      end
    end

    # the output as a String (a caller-supplied target is returned as given)
    def target! = @__buf ? __native__(:Cell, :get, @__buf) : @target

    def tag!(sym, *args, &block)
      super
      target!
    end
  end
end
