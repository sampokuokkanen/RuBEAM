# frozen_string_literal: true

class Pagy
  module Linkable
    protected

    # As pagy's, which has two names for one Hash (`container = params`): those are two values here
    def compose_page_url(page, **options)
      opts     = @options.merge(options)
      params   = @request.params
      root_key = opts[:root_key]
      changes  = { opts[:page_key]  => compose_page_param(page),
                   opts[:limit_key] => opts[:client_limit] && opts[:limit] }
      params   = root_key ? params.merge(root_key => __with(params[root_key] || {}, changes)) : __with(params, changes)

      if (querify = opts[:querify])
        params = querify.(params)
        unless params.is_a?(Hash)
          raise NotImplementedError, "pagy's :querify can't change the params it's given (a Hash is a value in RuBEAM): let it return the changed Hash"
        end
      end
      fragment = opts[:fragment].to_s.sub(/\A(?=[^#])/, '#')

      compose_url(opts[:absolute], opts[:path], params, fragment)
    end

    private def __with(hash, changes)
      changes.each { |k, v| v ? hash = hash.merge(k => v) : hash = hash.except(k) }
      hash
    end
  end
end
