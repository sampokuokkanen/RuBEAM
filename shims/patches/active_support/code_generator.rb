# frozen_string_literal: true

# RuBEAM: the same API as ActiveSupport's CodeGenerator, with its state in
# cells (RuBEAM's identity slots). Callers hand the generator to blocks
# (`CodeGenerator.batch(owner) { |gen| … gen.define_cached_method(…) { |batch|
# batch << "def …" } }`) that mutate it and the source buffers it yields;
# objects being values, each block would mutate its own copy. Through cells,
# every copy writes to the same state, which `execute` compiles at the end of
# the batch (RuBEAM.Eval: module_eval of source text at boot).
module ActiveSupport
  class CodeGenerator # :nodoc:
    # an append-only list of source fragments, shared by every copy
    class Buffer # :nodoc:
      def initialize(id)
        @id = id
      end

      def <<(source)
        __native__(:Cell, :set, @id, __native__(:Cell, :get, @id) + [source])
        self
      end

      def to_a
        __native__(:Cell, :get, @id)
      end
    end

    class << self
      def batch(owner, path, line)
        if owner.is_a?(CodeGenerator)
          yield owner
        else
          instance = new(owner, path, line)
          result = yield instance
          instance.execute
          result
        end
      end

      # namespace => anonymous module holding the compiled methods, reused
      # across batches (CRuby's MethodSet::METHOD_CACHES)
      def method_cache(namespace)
        caches = (@method_caches ||= {})
        caches[namespace] || (@method_caches = caches.merge(namespace => Module.new))[namespace]
      end
    end

    def initialize(owner, path, line)
      @owner = owner
      @path = path
      @line = line
      @sources = __native__(:Cell, :new, [])
      @namespaces = __native__(:Cell, :new, {})
    end

    def class_eval
      yield Buffer.new(@sources)
    end

    def define_cached_method(canonical_name, namespace:, as: nil)
      canonical_name = canonical_name.to_sym
      as = (as || canonical_name).to_sym
      all = __native__(:Cell, :get, @namespaces)
      set = all[namespace] || { sources: __native__(:Cell, :new, []), methods: {}, canonical: {} }

      unless set[:methods].key?(as)
        cache = CodeGenerator.method_cache(namespace)
        unless cache.method_defined?(canonical_name) || set[:canonical][canonical_name]
          yield Buffer.new(set[:sources])
        end
        set = set.merge(canonical: set[:canonical].merge(canonical_name => true), methods: set[:methods].merge(as => canonical_name))
      end

      __native__(:Cell, :set, @namespaces, all.merge(namespace => set))
      nil
    end

    def execute
      methods = __native__(:Cell, :get, @namespaces).flat_map do |namespace, set|
        cache = CodeGenerator.method_cache(namespace)
        sources = __native__(:Cell, :get, set[:sources])
        unless sources.empty?
          cache.module_eval("# frozen_string_literal: true\n" + sources.join(";"), @path, @line - 1)
        end

        set[:methods].map { |as, canonical_name| [as, cache.instance_method(canonical_name)] }
      end

      # (together: each write of a class's methods copies them all)
      __native__(:Record, :define_methods, self, @owner, methods)

      sources = __native__(:Cell, :get, @sources)
      unless sources.empty?
        @owner.class_eval("# frozen_string_literal: true\n" + sources.join(";"), @path, @line - 1)
      end
    end
  end
end
