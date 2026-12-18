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

# blank?/present? on core values are answered inline (Compiler.core_blank);
# an object's own blank? still runs, and keeps what it memoizes
class LazyBlank
  def initialize = (@loaded = nil)
  def blank? = (@loaded ||= [1]; @loaded.empty?)
  def loaded = @loaded
end
class PlainBlank; end
xs = [nil, false, true, 0, 1.5, "", " \t\n", "a", " x ", "　", "  ", "é", [], [nil], {}, {a: 1}, :"", :a, Hash.new(0), PlainBlank.new]
p xs.map { |x| x.blank? }
p xs.map { |x| x.present? }
lb = LazyBlank.new
p lb.blank?, lb.loaded
# a binary string beyond ASCII is never blank (shims/patches/…/blank.after.rb)
p ["\xA0".b, "\xFF\xFE".b, "  "].map(&:blank?)
