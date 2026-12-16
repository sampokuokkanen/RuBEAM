
# Corundum: the blocks of `scope`, `resources`, … all work on one mapper (see
# Corundum::Holder). The DSL itself is Rails'.
require "corundum/holder"

module ActionDispatch
  module Routing
    class Mapper
      include Corundum::Holder

      class Scope
        def with_frame(hash)
          @hash = @hash.merge(hash)
          self
        end

        # (where a resource that memoized its names goes back)
        def []=(key, value)
          @hash = @hash.merge(key => value)
        end
      end

      module Base
        private
          # a mounted engine generates its paths below where it's mounted
          def define_generate_prefix(app, name)
            route = @set.named_routes.get name
            url_helpers = @set.url_helpers

            script_namer = ->(options) do
              keys = route.segment_keys
              prefix_options = options.slice(*keys)
              prefix_options[:script_name] = "" if options[:original_script_name]
              prefix_options = (options[:_recall].slice(*keys)).merge(prefix_options) if options[:_recall]

              url_helpers.public_send("#{name}_path", prefix_options)
            end

            app.routes.define_mounted_helper(name, script_namer)
            app.routes.script_namer = script_namer
          end
      end

      module Resources
        def resources_path_names(options)
          @scope = @scope.with_frame(path_names: @scope[:path_names].merge(options))
        end
      end
    end
  end
end
