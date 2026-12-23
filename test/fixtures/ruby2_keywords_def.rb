class K
  ruby2_keywords def r(*args) = args
  def s(a) = a
  ruby2_keywords :r
end
p K.new.r(1, 2)
