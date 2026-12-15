# frozen_string_literal: true

# corundum: the state lives in the process dictionary (Thread.current[…] is
# per process, and a request runs in its own process), not on a Thread or
# Fiber object
module ActiveSupport
  module IsolatedExecutionState # :nodoc:
    def self.isolation_level = (Thread.current[:__as_ies_level] || :thread)

    def self.isolation_level=(level)
      unless %i(thread fiber).include?(level)
        raise ArgumentError, "isolation_level must be `:thread` or `:fiber`, got: `#{level.inspect}`"
      end
      Thread.current[:__as_ies_level] = level
    end

    def self.scope = Thread

    def self.state = (Thread.current[:__as_ies_state] || {})

    def self.[](key) = state[key]

    def self.[]=(key, value)
      s = state
      s[key] = value
      Thread.current[:__as_ies_state] = s
      value
    end

    def self.key?(key) = state.key?(key)

    def self.delete(key)
      s = state
      v = s.delete(key)
      Thread.current[:__as_ies_state] = s
      v
    end

    def self.clear
      Thread.current[:__as_ies_state] = {}
    end

    def self.context = self

    def self.share_with(other, except: [], &block)
      yield
    end
  end
end
