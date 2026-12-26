module Concurrent
  class Error < StandardError; end
  class ConfigurationError < Error; end
  class CancelledOperationError < Error; end
  class LifecycleError < Error; end
  class ImmutabilityError < Error; end
  class IllegalOperationError < Error; end
  class InitializationError < Error; end
  class RejectedExecutionError < Error; end
  class ResourceLimitError < Error; end
  class TimeoutError < Error; end
end
