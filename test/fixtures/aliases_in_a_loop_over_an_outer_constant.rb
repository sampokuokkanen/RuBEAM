module Texts
  NAMES = [:_, :n_].freeze
  module Tr
    def _(s) = "t:#{s}"
    def n_(*a) = "n:#{a.join}"
  end
  module Aliased
    include Tr
    NAMES.each { |m| alias_method "#{m.to_s.delete('_')}gettext", m }
  end
end
class Use; include Texts::Aliased; end
p Use.new.gettext("a"), Use.new.ngettext(1, 2), Use.new._("b")
