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

      def default_reaction(env)
        by = self.class.ancestors.take_while { |c| c != Base }.find { |c| c.is_a?(Class) && c.own_default_reaction }
        by ? send(by.own_default_reaction, env) : deny(env)
      end
    end
  end
end
