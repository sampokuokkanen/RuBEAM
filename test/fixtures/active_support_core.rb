require "active_support/core_ext/object/blank"
require "active_support/core_ext/enumerable"
require "active_support/core_ext/kernel/reporting"
require "active_support/core_ext/range/conversions"
require "active_support/core_ext/digest/uuid"

p "".blank?, " \n".blank?, nil.blank?, [].blank?, {}.blank?, "x".present?, 0.blank?, "".presence, "a".presence
p [1, 2, 3].index_by { |x| x * 10 }, %w[a bb].index_with(&:size), [1].many?, [1, 2].many?
p [{ a: 1, b: 2 }, { a: 3, b: 4 }].pluck(:a), [{ a: 1 }].pick(:a)
p [[1, 2]].sole, ["", nil, "x"].compact_blank, [3, 1, 2].in_order_of(:itself, [1, 2, 3])
p [3, 1, 2].maximum(:itself), %w[a bbb cc].minimum(:size)
p (1..5).to_fs, ("a".."c").to_fs(:db), ("a"..nil).to_fs(:db)
p suppress(ZeroDivisionError) { 1 / 0 }, silence_warnings { :quiet }
p Digest::UUID.uuid_v5(Digest::UUID::DNS_NAMESPACE, "example.com")
begin
  [].sole
rescue Enumerable::SoleItemExpectedError => e
  p e.message
end
