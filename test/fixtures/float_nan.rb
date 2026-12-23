def f(a, b) = a == b
def g(a, b) = a < b
i = Float::INFINITY
p f(i, i), g(1, i)
p (i - i), 0.0 / 0.0, i * 0, 0.0 * i, 1 / 0.0
n = Float::NAN
p n, n == n, n != n, n.nan?, 1.0.nan?, n.finite?, [n] == [n], n.class, 1 < n, n <=> 1, n + 1, 2 * n, f(n, n), n.is_a?(Float)
p i + i, i - 1, i * i, i * -i, -1 / 0.0, 1 / -0.0, 0 / 0.0, 7.0 / 2, i / i, i + -i, "#{n}"
def h(a, b) = a / b
p h(1.0, 0), h(1, 0.0), h(0.0, 0)
begin; n.to_i; rescue FloatDomainError => e; p e.message; end
begin; h(1, 0); rescue ZeroDivisionError => e; p e.message; end
case n when Float then p :float end
