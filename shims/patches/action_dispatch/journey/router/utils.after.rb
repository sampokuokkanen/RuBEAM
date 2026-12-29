
# RuBEAM: asked of every request's path: one pass over it, not three questions and a
# regexp. A path that isn't ASCII, or doesn't start with a slash, is Rails' to look at.
module ActionDispatch
  module Journey
    class Router
      class Utils
        class << self
          alias_method :__rails_normalized_path?, :normalized_path?

          def normalized_path?(path)
            known = __native__(:Params, :normalized, path)
            known.nil? ? __rails_normalized_path?(path) : known
          end
        end
      end
    end
  end
end
