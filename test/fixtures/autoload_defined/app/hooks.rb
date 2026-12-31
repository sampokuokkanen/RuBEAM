module App
  module Hooks
    def self.extended(base)
      base.class_eval { @told = [] }
    end

    def told = @told
    def tell(what) = @told += [what]
  end
end
