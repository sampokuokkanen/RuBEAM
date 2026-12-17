
module ActionView
  class Template
    def self.mime_types_implementation=(implementation)
      Types.implementation = implementation
    end
  end
end
