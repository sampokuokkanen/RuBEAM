# A Float without a precision is a BigDecimal of its first 16 digits
require "bigdecimal"
require "bigdecimal/util"
[0.1 + 0.2, 1.2345678901234567, -1.2345678901234567, 123456789012345678.0, 1e23, 1.0e-7, 0.1, 1.5].each do |f|
  p [BigDecimal(f, 0), BigDecimal(f), f.to_d, f.to_d(5), BigDecimal(f.to_s)].map(&:to_s)
end
