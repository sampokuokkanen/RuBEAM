# Corundum: a class's options (AbstractController::Base.inherited) are an
# InheritableOptions over its superclass's. In Ruby @parent is that object, so
# a setting made on the superclass later (`ActionController::Base.logger = l`
# after the app's controllers loaded) is seen by every subclass. Here @parent
# is a copy from when the subclass was made, and the setting was lost. Given
# the class whose options are the parent, a missing key is read from that
# class's options as they are now.
module ActiveSupport
  class InheritableOptions
    def initialize(parent = nil, owner = nil)
      @parent = parent
      @__owner = owner
      if owner
        super() { |h, k| owner.config._get(k) }
      elsif @parent.kind_of?(OrderedOptions)
        super() { |h, k| @parent._get(k) }
      elsif @parent
        super() { |h, k| @parent[k] }
      else
        super()
        @parent = {}
      end
    end

    def to_h
      __corundum_parent.to_h.merge(self)
    end

    def key?(key)
      super || __corundum_parent.key?(key)
    end

    def keys
      __corundum_parent.keys | super
    end

    def overridden?(key)
      parent = __corundum_parent
      !!(parent && parent.key?(key) && own_key?(key.to_sym))
    end

    def __corundum_parent
      @__owner ? @__owner.config : @parent
    end
  end
end
