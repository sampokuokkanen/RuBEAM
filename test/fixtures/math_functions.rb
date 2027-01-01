# Math, its edges too
# (to 13 digits: the last ones are the C library's)
def near(x) = x.is_a?(Array) ? x.map { |y| near(y) } : x.is_a?(Float) && x.finite? ? Float("%.13g" % x) : x
def show(*xs) = xs.each { |x| p near(x) }
def t
  yield
rescue => e
  "#{e.class}: #{e.message}"
end
show Math.atan2(1, 2), Math.atan2(-1, -2.5), Math.atan2(0, -1), Math.atan2(-0.0, -1), Math.atan2(0, 0), Math.atan2(1, 0)
show Math.asin(0.5), Math.acos(0.5), Math.asin(-1), Math.acos(1), t { Math.asin(1.1) }, t { Math.acos(-2) }
show Math.sinh(1), Math.cosh(1), Math.tanh(1), Math.asinh(1.5), Math.acosh(1.5), Math.atanh(0.5), t { Math.acosh(0.5) }, t { Math.atanh(2) }, Math.atanh(1), Math.atanh(-1)
show Math.exp(1), Math.log(8, 2), Math.log1p(0.5), Math.expm1(0.5), t { Math.log1p(-2) }, Math.log1p(-1)
show Math.erf(0.5), Math.erfc(0.5), Math.erf(3), Math.ldexp(0.5, 3), Math.ldexp(3, -1), Math.frexp(1234), Math.frexp(0.1), Math.frexp(0), Math.frexp(-3.5)
show Math.gamma(5), Math.gamma(23.0), t { Math.gamma(-1) }, Math.gamma(172), Math.gamma(0)
show t { Math.sqrt(-1) }, Math.cbrt(-27), Math.hypot(3, 4), t { Math.atan2("a", 1) }, t { Math.sin(nil) }, t { Math.sin }
show Math.atan2(3r, 4), Math.respond_to?(:atan2), Math.send(:atan2, 1, 1)
INF = Float::INFINITY
for f in %i[sqrt cbrt log log2 log10 sin cos tan asin acos atan sinh cosh tanh asinh acosh atanh exp log1p expm1 erf erfc frexp gamma]
  show [f, t { Math.send(f, INF) }, t { Math.send(f, -INF) }, t { Math.send(f, Float::NAN) }.inspect, t { Math.send(f, 0) }, t { Math.send(f, 1) }]
end
show Math.atan2(INF, 1), Math.atan2(1, INF), Math.atan2(-1, INF), Math.atan2(1, -INF), Math.atan2(INF, -INF), Math.atan2(-INF, INF)
show Math.hypot(INF, 1), Math.hypot(-INF, Float::NAN).nan?, Math.exp(1000), Math.exp(-1000), Math.sinh(-1000), Math.cosh(1000)
show Math.log(10**400), Math.log2(2**2000), Math.log10(10**400), Math.log(0, 2), Math.log(8, INF), t { Math.log(-1, 2) }, t { Math.log(2, -1) }
show Math.ldexp(1.0, 2000), Math.ldexp(1.0, -1074), Math.ldexp(-0.75, 1025), Math.ldexp(INF, 2), Math.frexp(5e-324), Math.ldexp(*Math.frexp(12.375))
show [0.001, 1.5, 7, 42.42, 1e-9, 1e20].map { |x| [Math.cbrt(x), Math.log1p(x), Math.asinh(x), Math.atan(x)] }
show Math::DomainError.superclass, Math::PI, Math::E
