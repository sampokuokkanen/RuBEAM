# Corundum: a Path holds its Root (`Path.new(self, …)`), and the Root holds its
# Paths. Under value semantics that isn't one root shared by all its paths:
# each Path gets a copy of the Root as it was, holding the paths before it,
# each with an older copy, so the structure doubles with every path added.
# Kept in memory it's shared and small; stored as class-level state (the app
# instance, once `config.x = …` goes back to it) it's copied whole: 8 GB for
# a new app's 40 paths. A Path here holds only the root's directory, which is
# all most of its methods read; Root#path= passes a new one on, and Root works
# out a path's children itself.
module Rails
  module Paths
    class Path
      # what a Path reads of its root: the directory
      class RootDir # :nodoc:
        attr_reader :path

        def initialize(path)
          @path = path
        end
      end

      def initialize(root, current, paths, options = {})
        @paths   = paths
        @current = current
        @root    = RootDir.new(root.path)
        @glob    = options[:glob]
        @exclude = options[:exclude]

        options[:autoload_once] ? autoload_once! : skip_autoload_once!
        options[:eager_load]    ? eager_load!    : skip_eager_load!
        options[:autoload]      ? autoload!      : skip_autoload!
        options[:load_path]     ? load_path!     : skip_load_path!
      end

      def current = @current

      def __with_root_path(path)
        @root = RootDir.new(path)
        self
      end

      def children
        raise NotImplementedError, "Rails::Paths::Path#children isn't supported under Corundum: a path doesn't hold its root; " \
          "use the root's keys (root.keys.select { |k| k.start_with?(path) })"
      end
    end

    class Root
      def path=(path)
        @path = path
        @root = @root.transform_values { |p| p.__with_root_path(path) }
      end

      def __children(path)
        keys.find_all { |k| k.start_with?(path.current) && k != path.current }.sort.map { |k| @root[k] }
      end
    end

    class Root
      private
        def filter_by(&block)
          all_paths.find_all(&block).flat_map { |path|
            paths = path.existent_directories
            paths - __children(path).flat_map { |p| yield(p) ? [] : p.existent_directories }
          }.uniq
        end
    end
  end
end
