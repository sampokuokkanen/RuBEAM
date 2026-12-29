# `require "json"` for RuBEAM: the json gem's API on a native parser and
# generator (RuBEAM::Native::JSON, OTP's :json). Output matches the gem.
module JSON
  # (the gem's it answers as: libraries ask)
  VERSION = "3.3.0"

  class JSONError < StandardError; end
  class ParserError < JSONError; end
  class NestingError < ParserError; end
  class GeneratorError < JSONError; end

  # raw JSON text, e.g. from a custom #to_json
  class Fragment
    attr_reader :json

    def initialize(json)
      @json = json
    end

    def to_json(*) = @json
  end

  def self.parse(source, **opts) = __native__(:JSON, :parse, source.to_s, opts)
  def self.parse!(source, **opts) = parse(source, **opts)

  def self.load(source, proc = nil, options = nil, **opts)
    raise NotImplementedError, "JSON.load on RuBEAM takes no proc: go through what it returns" if proc
    return nil if source.nil?

    source = source.read if source.respond_to?(:read)
    source.to_s.empty? ? nil : parse(source, **(options || {}), **opts)
  end

  def self.generate(obj, *_opts)
    json = __native__(:JSON, :generate_plain, obj)
    return json unless json == :fallback

    objects = __native__(:JSON, :objects, obj)
    return __native__(:JSON, :generate, __tree(obj), {}) if objects == :fallback

    __native__(:JSON, :generate_with, obj, objects.map { |o| o.to_json(State.new) })
  end
  def self.fast_generate(obj, *_opts) = generate(obj)
  def self.dump(obj, *_rest) = generate(obj)
  def self.pretty_generate(obj, *_opts) = __native__(:JSON, :generate, __tree(obj), { "pretty" => true })

  # what a generator passes to #to_json (ActiveSupport tells a direct call from
  # JSON.generate's by it)
  class State; end

  # core values as they are; anything else through its #to_json
  def self.__tree(obj)
    case obj
    when Hash
      h = {}
      obj.each { |k, v| h[k.is_a?(String) || k.is_a?(Symbol) ? k : k.to_s] = __tree(v) }
      h
    when Array then obj.map { |x| __tree(x) }
    when String, Integer, Float, NilClass, TrueClass, FalseClass, Symbol, Fragment then obj
    else Fragment.new(obj.to_json(State.new))
    end
  end
end

# Included, not defined on the classes, as the gem does: a module included later
# (ActiveSupport's encoder) wins, and its super comes back here.
module JSON
  module GeneratorMethods
    module Object
      def to_json(*) = to_s.to_json
    end

    module Value
      def to_json(*) = JSON.generate(self)
    end

    module Symbol
      def to_json(*) = JSON.generate(to_s)
    end
  end
end

class Object
  include JSON::GeneratorMethods::Object
end

class Hash
  include JSON::GeneratorMethods::Value
end

class Array
  include JSON::GeneratorMethods::Value
end

class String
  include JSON::GeneratorMethods::Value
end

class Integer
  include JSON::GeneratorMethods::Value
end

class Float
  include JSON::GeneratorMethods::Value
end

class NilClass
  include JSON::GeneratorMethods::Value
end

class TrueClass
  include JSON::GeneratorMethods::Value
end

class FalseClass
  include JSON::GeneratorMethods::Value
end

class Symbol
  include JSON::GeneratorMethods::Symbol
end

module Kernel
  def JSON(object, *args)
    object.is_a?(String) ? JSON.parse(object) : JSON.generate(object)
  end
end
