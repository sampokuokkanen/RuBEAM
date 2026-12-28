
# RuBEAM: a request is one object for everybody who holds it (see
# RuBEAM::Holder): the router sets its parameters and script name, and the
# app it goes to reads them. `request.env` is a copy.
require "rubeam/holder"

module ActionDispatch
  class Request
    include RuBEAM::Holder
  end
end

# RuBEAM: a GET or HEAD without a body has no request parameters, but Rails
# finds that out by asking Rack to parse the (empty) form, building the
# parameters from no pairs and looking up the action's param_encoding: about
# 10 us a request. Such a request gets the empty Hash that path gives, directly.
# (Rack's own form keys, rack.request.form_*, aren't set for it.) Anything with
# a body, or another method, goes through Rails.
module ActionDispatch
  class Request
    alias_method :__rails_POST, :POST

    def POST
      if !has_header?("action_dispatch.request.request_parameters") && !has_header?(TRANSFER_ENCODING) &&
          get_header("CONTENT_LENGTH").to_i == 0 && (m = get_header("REQUEST_METHOD")) && (m == "GET" || m == "HEAD")
        self.request_parameters = ActiveSupport::HashWithIndifferentAccess.new
      else
        __rails_POST
      end
    end
    alias :request_parameters :POST
  end
end

# RuBEAM: `env` is a value, so what a controller puts in its request isn't in the
# `env` of the middlewares around it. One that reads something there after the
# call puts one of these in `env` first, and has the controller's from it.
require "rubeam/holder"

module ActionDispatch
  class LeftEnv # :nodoc:
    include RuBEAM::Holder
    attr_accessor :env
  end
end

# RuBEAM: with no query string there are no query parameters, and Rails looks up
# the action's param_encoding and builds them all the same. With neither those nor
# request parameters, `parameters` is the path's: one Hash is built for it, not a
# copy, a merge and another merge. 8 us less for a request that has none.
module ActionDispatch
  class Request
    alias_method :__rails_GET, :GET

    def GET
      if !has_header?("action_dispatch.request.query_parameters") && ((qs = get_header("QUERY_STRING")).nil? || qs.empty?)
        set_header("action_dispatch.request.query_parameters", ActiveSupport::HashWithIndifferentAccess.new)
      else
        __rails_GET
      end
    end
    alias :query_parameters :GET

    alias_method :__rails_parameters, :parameters

    def parameters
      params = get_header("action_dispatch.request.parameters")
      return params if params
      return __rails_parameters unless request_parameters.empty? && query_parameters.empty?

      set_header("action_dispatch.request.parameters", ActiveSupport::HashWithIndifferentAccess.new(path_parameters))
    end
    alias :params :parameters
  end
end

# RuBEAM: the router sets each request's path parameters. Rails takes what it kept
# of the last ones out of `env`, finds the controller's class by its name, asks it
# for the action's encodings and puts both in `env`: four writes of the request, 4 us
# in all. The class a name gives is kept (none is ever reloaded), and `env` is
# written once. For a controller seen before, valid strings, and an action without
# encodings of its own: anything else goes Rails' way.
module ActionDispatch
  class Request
    alias_method :__rails_path_parameters=, :path_parameters=

    def path_parameters=(parameters)
      __matched(nil, parameters)
    end

    # its route (unless nil) and path parameters
    def __matched(route, parameters) # :nodoc:
      key = [self.class, parameters[:controller]]
      found = __native__(:Memo, :get, :controller_class, key)
      if found != :__missing__ && __native__(:View, :all_valid, parameters) && !found.action_encoding_template(parameters[:action])
        env = @env
        env.delete("action_dispatch.request.parameters")
        env["action_dispatch.request.path_parameters"] = parameters
        env["action_dispatch.request.controller_class"] = found
        env["action_dispatch.route"] = route if route
        @env = env
      else
        self.__rails_path_parameters = parameters
        found = @env["action_dispatch.request.controller_class"]
        __native__(:Memo, :put, :controller_class, key, found) if found
        self.route = route if route
      end
    end
  end
end

# RuBEAM: nearly every request for a page asks for HTML the same way: no format in
# its parameters, no extension in its path, not from XMLHttpRequest, and an Accept
# that is missing or a browser's. Rails goes through all of its questions, each a
# header or a parameter read again (5 us); here they're asked of `env`, read once.
# Any other answer is Rails' to work out.
module ActionDispatch
  class Request
    alias_method :__rails_formats, :formats

    def formats
      env = @env
      kept = env["action_dispatch.request.formats"]
      return kept if kept
      return __rails_formats unless __plain_html?(env) && (html = Mime[:html])

      set_header("action_dispatch.request.formats", [html])
    end

    # The Vary this request's response needs, or nil (ActionController::Rendering#_set_vary_header)
    def __vary # :nodoc:
      env = @env
      params = env["action_dispatch.request.parameters"]
      if params.nil? || env["HTTP_X_REQUESTED_WITH"]
        return should_apply_vary_header? ? vary_headers.join(", ") : nil
      end
      return if params["format"]

      Http::MimeNegotiation.ignore_accept_header ? "X-Requested-With" : "Accept, X-Requested-With"
    end

    private
      def __plain_html?(env)
        # (not read yet: reading them can fail, which Rails handles)
        params = env["action_dispatch.request.parameters"]
        return false if params.nil? || params["format"] || env["HTTP_X_REQUESTED_WITH"]

        accept = env["HTTP_ACCEPT"]
        unless accept.nil? || accept.empty?
          return false if Http::MimeNegotiation.strict_accept_header || !accept.match?(Http::MimeNegotiation::BROWSER_LIKE_ACCEPTS)
        end

        path = env["action_dispatch.original_path"] || env["PATH_INFO"]
        !path.nil? && !path.include?(".")
      end
  end
end

# RuBEAM: `request.format = :json` was lost: Rails writes it in the Hash `parameters`
# returns, a copy here. It's put back in the request.
module ActionDispatch
  class Request
    def format=(extension)
      self.formats = [extension]
    end

    def formats=(extensions)
      params = parameters
      params[:format] = extensions.first.to_s
      set_header("action_dispatch.request.parameters", params)
      set_header("action_dispatch.request.formats", extensions.map { |extension| Mime::Type.lookup_by_extension(extension) })
    end
  end
end
