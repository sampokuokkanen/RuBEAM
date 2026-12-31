require "bigdecimal"
%w[1.25 -3e10 0 100 0.001 123456789.000100 NaN Infinity -Infinity 1e-20].each { |s| p BigDecimal(s).split }
