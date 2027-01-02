# RuBEAM: nearly no request is for a file, and Rails takes its path apart to see that (17 us here, 3 in CRuby). A
# path of plain names is looked up in one native call, by the names Rails would look for first: the top one, and for
# a path of one name that with `.html` and the compressed ones too. Where one is there, and for any other path,
# Rails goes on as it is. (In find_file: Rails has looked at the method there.)
module ActionDispatch
  class FileHandler
    alias_method :__rails_initialize, :initialize

    def initialize(root, **options)
      __rails_initialize(root, **options)
      # (after a name: what's added to it, as in root_entry_or_precompressed?)
      compressed = @precompressed.filter_map { |encoding| PRECOMPRESSED.fetch(encoding) }
      @__endings = [""] + (compressible?("text/plain") ? compressed : []) +
        [".html"] + (compressible?("text/html") ? compressed.map { |ending| ".html#{ending}" } : [])
    end

    private
      alias_method :__rails_find_file, :find_file

      def find_file(path_info, env)
        return if defined?(::ActionController::Base) && ::ActionController::Base.default_static_extension == ".html" && __rails_looks? &&
          __native__(:Files, :nothing_for?, @root, path_info, @__endings)
        __rails_find_file(path_info, env)
      end

      LOOKS = %i[clean_path each_candidate_filepath try_files try_precompressed_files each_precompressed_filepath file_readable?
        root_entry? root_entry_or_precompressed? compressible?].freeze
      private_constant :LOOKS

      # Is a file looked for by Rails' methods: not in a subclass, and with none of them given by a module in front? (`prepend`
      # is resolved when compiling, and leaves the class's own under this name.)
      def __rails_looks?
        own = __native__(:Facts, :get, :static_files, self.class, :methods)
        return own unless :__missing__ == own

        __native__(:Facts, :keep, :static_files, self.class,
          instance_of?(FileHandler) && LOOKS.none? { |name| self.class.private_method_defined?("__prepended_#{name}") }, :methods)
      end
  end
end
