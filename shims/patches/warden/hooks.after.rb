# RuBEAM: `_on_request.send(method, [block, options])` adds to the Array that a reader returned, by a
# method whose name is computed: a copy here. What each registers is set on the class instead.
module Warden
  module Hooks
    def after_set_user(options = {}, method = :push, &block)
      raise BlockNotGiven unless block_given?

      if options.key?(:only)
        options = options.except(:only).merge(event: options[:only])
      elsif options.key?(:except)
        options = options.except(:except).merge(event: [:set_user, :authentication, :fetch] - Array(options[:except]))
      end
      @_after_set_user = __hooks_with(_after_set_user, method, [block, options])
    end

    def before_failure(options = {}, method = :push, &block)
      raise BlockNotGiven unless block_given?
      @_before_failure = __hooks_with(_before_failure, method, [block, options])
    end

    def after_failed_fetch(options = {}, method = :push, &block)
      raise BlockNotGiven unless block_given?
      @_after_failed_fetch = __hooks_with(_after_failed_fetch, method, [block, options])
    end

    def before_logout(options = {}, method = :push, &block)
      raise BlockNotGiven unless block_given?
      @_before_logout = __hooks_with(_before_logout, method, [block, options])
    end

    def on_request(options = {}, method = :push, &block)
      raise BlockNotGiven unless block_given?
      @_on_request = __hooks_with(_on_request, method, [block, options])
    end

    private

    def __hooks_with(hooks, method, hook)
      case method
      when :push, :append then [*hooks, hook]
      when :unshift, :prepend then [hook, *hooks]
      else raise ArgumentError, "a hook is added with :push or :unshift, not #{method.inspect}"
      end
    end
  end
end
