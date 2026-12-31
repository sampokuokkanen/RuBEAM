
module ActionDispatch
  module Journey
    class Route
      # the verbs it answers to, nil for all
      def via_verbs = verb.empty? ? nil : verb.split("|")

      # nothing to check but what the compiled clauses did
      def __plain? = path.anchored && constraints.empty? # :nodoc:

      def __path_parts(names) = @path_formatter.__parts(names) # :nodoc:

      # (asked after eager_load!, which drops path.ast)
      def glob? = path.spec.any?(&:star?)
    end
  end
end
