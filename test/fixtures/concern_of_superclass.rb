# A concern named as the superclass has it: Execution::Dispatching, in a class that inherits
# from Execution. Its class methods and its `included` block are the including class's too.
module Queued
  class Execution
    module Dispatching
      def self.included(base)
        base.extend(ClassMethods)
        base.class_eval { @dispatched = [name] }
      end

      module ClassMethods
        def dispatch(ids) = "#{name} dispatches #{ids}"
        def dispatched = @dispatched
      end

      def dispatch = self.class.dispatch([1])
    end
  end

  class Later < Execution
  end

  class Scheduled < Later
    include Dispatching
    class << self
      def dispatch_all = dispatch([1, 2])
    end
  end
end

module Dispatching
  def self.included(base) = raise("the top level's, which a superclass' comes before")
end

p Queued::Scheduled.dispatch([3]), Queued::Scheduled.dispatch_all, Queued::Scheduled.new.dispatch
p Queued::Scheduled.dispatched, Queued::Later.respond_to?(:dispatch), Queued::Scheduled.include?(Queued::Execution::Dispatching)
