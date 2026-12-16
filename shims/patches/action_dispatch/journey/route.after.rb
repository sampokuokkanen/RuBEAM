
module ActionDispatch
  module Journey
    class Route
      # the verbs it answers to, nil for all
      def via_verbs = verb.empty? ? nil : verb.split("|")

      # (asked after eager_load!, which drops path.ast)
      def glob? = path.spec.any?(&:star?)
    end
  end
end
