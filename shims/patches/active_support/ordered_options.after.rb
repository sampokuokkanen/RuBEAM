# RuBEAM: a class's options (AbstractController::Base.inherited) are an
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

    # (the same as by the blocks above, which call each other up to the class that has it: 2 us for a controller's setting)
    def [](key)
      key = key.to_sym
      at = self
      while at.is_a?(InheritableOptions)
        own = __native__(:Options, :own, at, key)
        return own[0] if own
        return at._get(key) if at.__own_default?
        at = at.__rubeam_parent
      end
      at && at[key]
    end

    # (a default that a program gives it takes the parent's place)
    def default=(value)
      @__own_default = true
      super
    end

    def default_proc=(block)
      @__own_default = true
      super
    end

    def __own_default? = @__own_default ? true : false

    def to_h
      __rubeam_parent.to_h.merge(self)
    end

    def key?(key)
      super || __rubeam_parent.key?(key)
    end

    def keys
      __rubeam_parent.keys | super
    end

    def overridden?(key)
      parent = __rubeam_parent
      !!(parent && parent.key?(key) && own_key?(key.to_sym))
    end

    def __rubeam_parent
      @__owner ? @__owner.config : @parent
    end
  end
end
