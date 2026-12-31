
# RuBEAM: routes come from the compiled clauses (see Journey::Routes#find), one
# after the other in order of precedence. The first is nearly always the one, with
# nothing left to check: it's served without the blocks and the request's other
# writes that going on to the next would need.
module ActionDispatch
  module Journey
    class Router
      def eager_load!
        routes.matcher
        nil
      end

      def serve(req)
        from = 0
        verb = req.request_method
        unless verb == "HEAD"
          route, params = routes.find(verb, req.path_info, 0)
          return [404, { Constants::X_CASCADE => "pass" }, ["Not Found"]] unless route

          if params && route.__plain?
            # (`path_parameters` would put an empty Hash in `env` first)
            before = req.get_header("action_dispatch.request.path_parameters") || {}
            req.__matched(route, __parameters(before, route, params))
            return __serve_matched(req, route, before)
          end
        end

        __serve_from(req, from)
      end

      # its route found and its parameters set: only when its app passes are there others to try
      def __serve_matched(req, route, before) # :nodoc:
        response = route.app.serve(req)
        return response unless response[1][Constants::X_CASCADE] == "pass"

        body = response[2]
        body.close if body.respond_to?(:close)
        req.path_parameters = before
        __serve_from(req, route.precedence + 1)
      end

      def __serve_from(req, from) # :nodoc:
        recognize(req, from) do |route, parameters|
          req.path_parameters = parameters
          req.route = route

          _, headers, body = response = route.app.serve(req)

          return response unless headers[Constants::X_CASCADE] == "pass"

          body.close if body.respond_to?(:close)
        end

        [404, { Constants::X_CASCADE => "pass" }, ["Not Found"]]
      end

      def recognize(req, from = 0)
        path_info   = req.path_info
        req_params  = req.path_parameters
        script_name = req.script_name

        verb = req.request_method
        if verb == "HEAD"
          verb = routes.names_head? && each_match(req, "HEAD!", path_info) { |*| break true } ? "HEAD!" : "GET"
        end

        each_match(req, verb, path_info, from) do |route, params, match_data|
          path_parameters = __parameters(req_params, route, params)

          if route.path.anchored
            yield(route, path_parameters)
          else
            req.script_name = (script_name.to_s + match_data.to_s).chomp("/")
            rest = match_data.post_match
            req.path_info = rest.start_with?("/") ? rest : "/" + rest

            yield(route, path_parameters)

            req.script_name = script_name
            req.path_info = path_info
          end

          req.path_parameters = req_params
        end
      end

      private
        def __parameters(before, route, params)
          found = before.empty? ? route.defaults : before.merge(route.defaults)
          params.each do |name, val|
            found[name.to_sym] = val.include?("%") ? CGI.unescapeURIComponent(val) : val
          end
          found
        end

        # route, [[name, value]], the regexp's match (when it was needed)
        def each_match(req, verb, path_info, from = 0)
          while (route, params = routes.find(verb, path_info, from))
            break unless route
            from = route.precedence + 1

            match_data = nil
            unless params
              match_data = route.path.match(path_info)
              next unless match_data
              params = match_data.names.zip(match_data.captures).select { |_, v| v }
            end

            next unless route.constraints.empty? || constraints_match?(route, req, verb)
            yield route, params, match_data
          end
          nil
        end

        # (a HEAD request is matched as the GET it stands for)
        def constraints_match?(route, req, verb)
          return route.matches?(req) if verb == req.request_method || verb == "HEAD!"

          get = req.dup
          get.request_method = verb
          route.matches?(get)
        end
    end
  end
end
