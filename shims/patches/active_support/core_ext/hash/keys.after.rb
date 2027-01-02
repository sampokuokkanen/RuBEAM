# RuBEAM: Rails asks for symbol or string keys wherever options are passed on, and nearly always they are that already.
# One native pass over the keys instead of a block for each; keys of other kinds, and a Hash's subclasses, go Rails' way.
class Hash
  alias_method :__rails_symbolize_keys, :symbolize_keys
  alias_method :__rails_stringify_keys, :stringify_keys

  def symbolize_keys
    keyed = __native__(:Keys, :symbols, self)
    __rubeam_undef?(keyed) ? __rails_symbolize_keys : keyed
  end
  alias_method :to_options, :symbolize_keys

  def stringify_keys
    keyed = __native__(:Keys, :strings, self)
    __rubeam_undef?(keyed) ? __rails_stringify_keys : keyed
  end

  def symbolize_keys!
    keyed = __native__(:Keys, :symbols, self)
    __rubeam_undef?(keyed) ? transform_keys! { |key| key.to_sym rescue key } : replace(keyed)
  end
  alias_method :to_options!, :symbolize_keys!

  def stringify_keys!
    keyed = __native__(:Keys, :strings, self)
    __rubeam_undef?(keyed) ? transform_keys!(&:to_s) : replace(keyed)
  end
end
