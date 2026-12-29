# frozen_string_literal: true
# RuBEAM: Rails' autoloaders without Zeitwerk. Zeitwerk loads a constant's
# file the first time the constant is read, by decorating Kernel#require and
# registering Module#autoload: a program that grows at run time. RuBEAM
# compiles a closed program, so everything an app can reach is loaded already,
# and "autoloading" and "eager loading" have nothing left to do. The loaders
# keep their configuration (dirs, ignored paths, callbacks) so the
# initializers that set them up run unchanged. Reloading can't be had: code is
# compiled, so enable_reloading raises.
require_relative "autoloaders/inflector"

require "zeitwerk"

module Rails
  class Autoloaders # :nodoc:
    include Enumerable

    attr_reader :main, :once

    def initialize
      @main = Zeitwerk::Loader.new
      @main.tag = "rails.main"
      @main.inflector = Inflector

      @once = Zeitwerk::Loader.new
      @once.tag = "rails.once"
      @once.inflector = Inflector
    end

    def each
      yield main
      yield once
    end

    def logger=(logger)
      each { |loader| loader.logger = logger }
    end

    def log!
      each(&:log!)
    end

    def zeitwerk_enabled?
      true
    end
  end
end
