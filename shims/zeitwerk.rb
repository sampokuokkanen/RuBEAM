# frozen_string_literal: true
# `require "zeitwerk"`: its loaders without the loading, for Rails' autoloaders (see
# shims/patches/rails/autoloaders.rb) and for gems that load themselves with one.
require "rubeam/holder"

module Zeitwerk
  class Inflector
    include RuBEAM::Holder

    def initialize = @overrides = {}
    def camelize(basename, _abspath) = @overrides[basename] || basename.split("_").map { |w| w[0].upcase + w[1..] }.join
    def inflect(overrides) = @overrides.merge!(overrides)
  end

  class Loader
    # (`Rails.autoloaders.main.ignore(…)`: the one loader, not a copy)
    include RuBEAM::Holder

    attr_accessor :tag, :inflector, :logger

    def self.eager_load_all; end

    # The gem's files are found when the program is compiled (RuBEAM.Loader.gem_files):
    # one is part of it when something names its constant.
    def self.for_gem(warn_on_extra_files: true) = new.tap { |loader| loader.inflector = Inflector.new }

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
