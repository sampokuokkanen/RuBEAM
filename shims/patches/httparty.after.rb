# rubeam: the accessors that ModuleInheritableAttributes defines as the program runs, for each class
module HTTParty
  module ClassMethods
    def default_options
      @default_options = ModuleInheritableAttributes.hash_deep_dup(superclass.default_options.merge(@default_options)) if @__inherits
      @default_options
    end

    def default_options=(options)
      @default_options = options
    end

    def default_cookies
      @default_cookies = ModuleInheritableAttributes.hash_deep_dup(superclass.default_cookies.merge(@default_cookies)) if @__inherits
      @default_cookies
    end

    def default_cookies=(cookies)
      @default_cookies = cookies
    end
  end
end
