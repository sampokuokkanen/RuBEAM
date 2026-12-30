# RuBEAM: the gem makes a module whose singleton class has a `===` made with define_method.
# Methods are compiled with the program, so with_retries (retryable.after.rb) gets the list
# itself, and rescues the classes in it.
module Faraday
  module Retry
    class Middleware
      def build_exception_matcher(exceptions) = exceptions
    end
  end
end
