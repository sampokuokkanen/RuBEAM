# RuBEAM: nearly no request is for a file, and Rails takes its path apart to see that (17 us here, 3 in CRuby). A
# path of plain names is looked up in one native call, by the names Rails would look for first: the top one, and for
# a path of one name that with `.html` and the compressed ones too. Where one is there, and for any other path,
# Rails goes on as it is.
module ActionDispatch
  class FileHandler
    alias_method :__rails_attempt, :attempt
    alias_method :__rails_initialize, :initialize

    def initialize(root, **options)
      __rails_initialize(root, **options)
      # (after a name: what's added to it, as in root_entry_or_precompressed?)
      compressed = @precompressed.filter_map { |encoding| PRECOMPRESSED.fetch(encoding) }
      @__endings = [""] + (compressible?("text/plain") ? compressed : []) +
        [".html"] + (compressible?("text/html") ? compressed.map { |ending| ".html#{ending}" } : [])
    end

    def attempt(env)
      return if instance_of?(FileHandler) && defined?(::ActionController::Base) && ::ActionController::Base.default_static_extension == ".html" &&
        __native__(:Files, :nothing_for?, @root, env[::Rack::PATH_INFO], @__endings)
      __rails_attempt(env)
    end
  end
end
