
# RuBEAM: every request's parameters are filtered for the log, a regexp for each key and
# each pair put in a new Hash through its own `[]=`. Nearly every filter is a list of
# words, and the parameters are plain values: those are gone through once, with the
# words as a tree (6 us -> 1.4). A filter with procs, dotted keys or keys matched whole, and
# parameters of any other kind, are filtered Rails' way.
module ActiveSupport
  class ParameterFilter
    alias_method :__rails_compile_filters!, :compile_filters!
    alias_method :__rails_filter, :filter

    def filter(params)
      if @__words
        found = __native__(:Params, :filter, params, @__words, @__others, @mask)
        return found unless found == :__missing__
      end
      __rails_filter(params)
    end

    private
      def compile_filters!(filters)
        __rails_compile_filters!(filters)
        return if @no_filters || @blocks || @deep_regexps || @exact_string_keys || @exact_line_keys

        @__words, @__others = __native__(:Params, :words, @regexps)
      end
  end
end
