inf = Float::INFINITY
p Math.hypot(1e200, 1e200), Math.hypot(1e300, 1), Math.hypot(3e-170, 4e-170), Math.hypot(0, 0), Math.hypot(-3, 4), Math.hypot(1.7e308, 1.7e308)
p Math.expm1(-1e300), Math.expm1(-800)
[inf, -inf, Float::NAN].each do |n|
  Math.ldexp(1, n)
rescue RangeError => e
  puts e.message
end
p Math.atan2(-0.0, -inf), Math.atan2(0.0, -inf), Math.atan2(-0.0, inf), Math.atan2(-1, -inf), Math.sqrt(-0.0)
p Math.log(0.5, 0), Math.log(0, 0), Math.log(0, inf), Math.log(0, Float::NAN), Math.log(Float::NAN, 2), Math.log(8, 2)
[[-1, Float::NAN], [Float::NAN, -1], [2, -1]].each do |x, b|
  Math.log(x, b)
rescue Math::DomainError => e
  puts e.message
end

# the exponent is a C int, and an integer past a Float's range is an infinity
def t
  p yield
rescue => e
  p e.class, e.message
end
t { Math.ldexp(1.5, 10**30) }
t { Math.ldexp(1.0, 10**12) }
t { Math.ldexp(1.0, -10**12) }
t { Math.ldexp(1.0, 2**31 - 1) }
t { Math.ldexp(1.0, -2**31) }
t { Math.ldexp(0.0, 2**31 - 1) }
t { Math.ldexp(1.0, 3000) }
t { Math.ldexp(1.0, 2.9) }
t { Math.sqrt(10**400) }
t { Math.cbrt(10**400) }
t { Math.hypot(10**400, 1) }
t { Math.sin(10**400).nan? }
t { Math.atan(-10**400) }
t { Math.frexp(10**400) }
t { Math.exp(10**400) }
t { Math.atan2(10**400, 1) }
p Math.sqrt(2**1024 - 1), Math.sqrt(2**1023).finite?, Math.exp(-(2**1024 - 1))
