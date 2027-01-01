# RuBEAM: a subclass's `default_options key: value` and `default_reaction :drop_session` define methods as the
# class loads, over the ones compiled here. They're settings of the class instead, which the two methods read.
module Rack
  module Protection
    class Base
      class << self
        attr_reader :own_default_options, :own_default_reaction
      end

      def self.default_options(options)
        @own_default_options = (@own_default_options || {}).merge(options)
      end

      def self.default_reaction(reaction)
        @own_default_reaction = reaction
      end

      def default_options
        self.class.ancestors.take_while { |c| c != Base }.reverse.reduce(DEFAULT_OPTIONS) do |options, c|
          c.is_a?(Class) ? options.merge(c.own_default_options || {}) : options
        end
      end

      # (the gem's own by name: that's how a change of env is known to come back from them, which `send` of a name that's
      # only known as it runs doesn't tell. The last line gives back what a reaction of one's own changed, too)
      def default_reaction(env)
        case reaction = __default_reaction
        when :deny then deny(env)
        when :drop_session then drop_session(env)
        when :report then report(env)
        else send(reaction, env)
        end
      end

      def react(env)
        reaction = options[:reaction]
        result = reaction == :default_reaction ? default_reaction(env) : __react(reaction, env)
        result if (Array === result) && (result.size == 3)
      end

      def __react(reaction, env)
        case reaction
        when :drop_session then drop_session(env)
        when :report then report(env)
        else send(reaction, env)
        end
      end

      def __default_reaction
        by = self.class.ancestors.take_while { |c| c != Base }.find { |c| c.is_a?(Class) && c.own_default_reaction }
        by ? by.own_default_reaction : :deny
      end

      # (a session that's a Hash is a copy when a method returns it: emptied in env. Rack's sessions are objects)
      def drop_session(env)
        return unless session? env

        if session(env).instance_of?(Hash) then env[options[:session_key]] = {} else session(env).clear end

        return if ["1", "true"].include?(ENV["RACK_PROTECTION_SILENCE_DROP_SESSION_WARNING"])

        warn env, "session dropped by #{self.class}"
      end
    end
  end
end
