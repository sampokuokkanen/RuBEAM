# RuBEAM: the object is what the representer returns; the one given to it is a value, and stays empty
module Google
  module Apis
    module Core
      class ApiCommand
        def decode_response_body(content_type, body)
          return super unless response_representation
          return super if options && options.skip_deserialization
          return super if content_type.nil?
          return nil unless content_type.start_with?(JSON_CONTENT_TYPE)
          body = "{}" if body.empty?
          response_representation.new(response_class.new).from_json(body, unwrap: response_class)
        end
      end
    end
  end
end
