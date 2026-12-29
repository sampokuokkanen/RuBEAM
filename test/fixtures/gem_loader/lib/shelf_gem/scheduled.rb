module ShelfGem
  class Scheduled < Execution
    include Dispatching
    def type = "scheduled"

    class << self
      def go_twice = [go, go]
    end
  end
end
