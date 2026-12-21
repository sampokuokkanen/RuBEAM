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

    # (each key its own entry, Corundum::Native::ExecutionState: one Hash
    # rebuilt and stored back on every write cost a few calls a read)
    def self.[](key) = __native__(:ExecutionState, :get, key)
    def self.[]=(key, value) = __native__(:ExecutionState, :put, key, value)
    def self.key?(key) = __native__(:ExecutionState, :key?, key)
    def self.delete(key) = __native__(:ExecutionState, :delete, key)
    def self.clear = __native__(:ExecutionState, :clear)

    def self.context = self

    def self.share_with(other, except: [], &block)
      yield
    end
  end
end
