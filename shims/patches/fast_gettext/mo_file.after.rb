# rubeam: `eval("->(n) { … }", nil, …)` of a file's plural rule, which is an expression of n alone
module FastGettext
  class MoFile
    private
      def read_pluralisation_rule
        (data[''] || '').split("\n").each do |line|
          if /^Plural-Forms:\s*nplurals\s*=\s*(\d*);\s*plural\s*=\s*([^;]*)\n?/ =~ line
            return instance_eval("->(n) { #{$2} }")
          end
        end
        nil
      end
  end
end
