# Corundum: a value that is all Hashes, Arrays, Strings, numbers and the like is
# encoded and escaped in one native call (Corundum.Native.JSON.encode_plain): a
# JSON column's Hash took 4.2 µs here, most of it a copy made by as_json and
# another by jsonify. A value with any other object in it goes Rails' way.
module ActiveSupport
  module JSON
    module Encoding
      class JSONGemEncoder
        alias_method :__rails_encode, :encode

        def encode(value)
          opts = @options
          if opts.empty?
            json = __native__(:JSON, :encode_plain, value, Encoding.escape_html_entities_in_json ? true : false, Encoding.escape_js_separators_in_json ? true : false)
          elsif opts.size == 1 && opts[:escape] == false
            json = __native__(:JSON, :encode_plain, value, false, false)
            # (as the encoder for newer json gems, which doesn't hand `escape` to as_json)
            return stringify(jsonify(value)) if json == :fallback
          else
            return __rails_encode(value)
          end
          json == :fallback ? __rails_encode(value) : json
        end
      end
    end
  end
end
