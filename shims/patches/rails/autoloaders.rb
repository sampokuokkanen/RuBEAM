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

module Zeitwerk
  class Loader
    # (`Rails.autoloaders.main.ignore(…)`: the one loader, not a copy)
    include RuBEAM::Holder

    attr_accessor :tag, :inflector, :logger

    def self.eager_load_all; end

    def initialize
      @dirs = []
      @ignored = []
      @not_eager = []
      @on_load = []
      @on_unload = []
    end

    def dirs(namespaces: false, ignored: false) = namespaces ? @dirs.to_h { |d| [d, Object] } : @dirs.dup

    def push_dir(path, namespace: Object)
      @dirs << path.to_s
    end

    def do_not_eager_load(*paths) = @not_eager.concat(paths.flatten.map(&:to_s))
    def ignore(*paths) = @ignored.concat(paths.flatten.map(&:to_s))
    def collapse(*paths) = nil
    def setup = nil
    def eager_load(force: false) = nil
    def eager_load_dir(path) = nil
    def eager_load_namespace(mod) = nil
    def log! = nil
    def reloading_enabled? = false

    def on_load(cpath = :ANY, &block) = @on_load << block
    def on_unload(cpath = :ANY, &block) = @on_unload << block
    def on_setup(&block) = block.call

    def enable_reloading
      raise NotImplementedError, "code reloading isn't supported under RuBEAM: the program is compiled; " \
        "set config.enable_reloading = false and restart to pick up changes"
    end

    def reload
      enable_reloading
    end
  end
end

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
