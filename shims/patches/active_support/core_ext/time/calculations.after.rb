# Corundum: every time that's assigned is cut to its column's precision, with
# `change(nsec:)`. That took the time apart and put it together again.
class Time
  alias_method :__rails_change, :change

  def change(options)
    nsec = options[:nsec]
    if options.size == 1 && nsec.is_a?(Integer) && nsec >= 0 && nsec < 1_000_000_000
      return Time.__raw(@__ns.div(1_000_000_000) * 1_000_000_000 + nsec, @__utc ? nil : @__off)
    end
    __rails_change(options)
  end
end
