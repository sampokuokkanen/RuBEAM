# RuBEAM: `request.env` is a copy, so the request's CSRF token is kept with
# set_header and delete_header, which change the request's own. And strings have
# no encoding tag: a decoded token is random bytes, some of which look like UTF-8
# characters, so it's measured and cut in bytes.
module ActionController
  module RequestForgeryProtection
    def reset_csrf_token(request)
      request.delete_header(CSRF_TOKEN)
      csrf_token_storage_strategy.reset(request)
    end
  end

  module RequestForgeryProtection
    private

    def real_csrf_token(_session = nil)
      csrf_token = request.get_header(CSRF_TOKEN)

      if csrf_token.nil?
        csrf_token = csrf_token_storage_strategy.fetch(request) || generate_csrf_token
        request.set_header(CSRF_TOKEN, csrf_token)
      end

      if @_real_csrf_token_source == csrf_token
        @_real_csrf_token
      else
        @_real_csrf_token_source = csrf_token
        @_real_csrf_token = decode_csrf_token(csrf_token)
      end
    end

    alias_method :__rails_xor_byte_strings, :xor_byte_strings
    # (a byte at a time, each of them a copy of the String: 12 us)
    def xor_byte_strings(s1, s2) = __native__(:Digest, :xor, s1, s2) || __rails_xor_byte_strings(s1, s2)

    def valid_authenticity_token?(session, encoded_masked_token)
      return false if !encoded_masked_token.is_a?(String) || encoded_masked_token.empty?

      begin
        masked_token = decode_csrf_token(encoded_masked_token)
      rescue ArgumentError
        return false
      end

      if masked_token.bytesize == AUTHENTICITY_TOKEN_LENGTH
        compare_with_real_token masked_token
      elsif masked_token.bytesize == AUTHENTICITY_TOKEN_LENGTH * 2
        csrf_token = unmask_token(masked_token)

        compare_with_global_token(csrf_token) ||
          compare_with_real_token(csrf_token) ||
          valid_per_form_csrf_token?(csrf_token)
      else
        false
      end
    end

    def unmask_token(masked_token)
      one_time_pad = masked_token.byteslice(0, AUTHENTICITY_TOKEN_LENGTH)
      encrypted_csrf_token = masked_token.byteslice(AUTHENTICITY_TOKEN_LENGTH, AUTHENTICITY_TOKEN_LENGTH)
      xor_byte_strings(one_time_pad, encrypted_csrf_token)
    end
  end
end
