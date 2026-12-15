# `require "json"` for Corundum: the json gem's API on a native parser and
# generator (Corundum::Native::JSON, OTP's :json). Output matches the gem.
module JSON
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

  def self.load(source, *_rest)
    return nil if source.nil?

    parse(source.respond_to?(:read) ? source.read : source)
  end

  def self.generate(obj, *_opts) = __native__(:JSON, :generate, __tree(obj), {})
  def self.fast_generate(obj, *_opts) = generate(obj)
  def self.dump(obj, *_rest) = generate(obj)
  def self.pretty_generate(obj, *_opts) = __native__(:JSON, :generate, __tree(obj), { "pretty" => true })

  # core values as they are; anything else through its #to_json
  def self.__tree(obj)
    case obj
    when Hash
      h = {}
      obj.each { |k, v| h[k.is_a?(String) || k.is_a?(Symbol) ? k : k.to_s] = __tree(v) }
      h
    when Array then obj.map { |x| __tree(x) }
    when String, Integer, Float, NilClass, TrueClass, FalseClass, Symbol, Fragment then obj
    else Fragment.new(obj.to_json)
    end
  end
end

class Object
  def to_json(*) = to_s.to_json
end

class Hash
  def to_json(*) = JSON.generate(self)
end

class Array
  def to_json(*) = JSON.generate(self)
end

class String
  def to_json(*) = JSON.generate(self)
end

class Symbol
  def to_json(*) = JSON.generate(to_s)
end

class Integer
  def to_json(*) = to_s
end

class Float
  def to_json(*) = JSON.generate(self)
end

class NilClass
  def to_json(*) = "null"
end

class TrueClass
  def to_json(*) = "true"
end

class FalseClass
  def to_json(*) = "false"
end

module Kernel
  def JSON(object, *args)
    object.is_a?(String) ? JSON.parse(object) : JSON.generate(object)
  end
end
