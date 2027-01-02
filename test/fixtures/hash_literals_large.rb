# Large literals, and **, run by the interpreter too
def options(**o) = o
h = { k0: 0, k1: 1, k2: 2, k3: 3, k4: 4, k5: 5, k6: 6, k7: 7, k8: 8, k9: 9, k10: 10, k11: 11, k12: 12, k13: 13, k14: 14, k15: 15, k16: 16, k17: 17, k18: 18, k19: 19, k20: 20, k21: 21, k22: 22, k23: 23, k24: 24 }
o = options(k0: 0, k1: 1, k2: 2, k3: 3, k4: 4, k5: 5, k6: 6, k7: 7, k8: 8, k9: 9, k10: 10, k11: 11, k12: 12, k13: 13, k14: 14, k15: 15, k16: 16, k17: 17, k18: 18, k19: 19, k20: 20, k21: 21, k22: 22, k23: 23, k24: 24)
p({ h => :found }[o], h == o, h.eql?(o), h.size, [h, o].uniq.size)
p options(**h).size, options(a: 1, **h).size, h.merge(z: 1).size
def opt(x, **kw) = [x, kw.size]
p opt(1, **h)
p h.dig(:k3), h.map { |k, v| v }.sum
case h
in { k0: Integer => z } then p z
end
h = { a: 1, b: 2 }
p options(**h), options(c: 1, **h), { c: 3, **h }, options(**{ a: 1, **h })
