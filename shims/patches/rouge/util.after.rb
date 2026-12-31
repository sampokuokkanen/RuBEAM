# RuBEAM: `own_keys.concat(…)` adds to what a method returned, a copy here
module Rouge
  class InheritableHash
    def keys = (own_keys + parent.keys).uniq
  end
end
