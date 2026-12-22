# an underscore parameter may repeat: the values needn't be equal
def two = yield(1, 2, 3)
def pair = yield([1, 2])
def m(_, _, c) = c
two { |_, _, c| p c }
pair { |_, _| p :ok }
p [[1, 2, 3], [4, 5, 6]].map { |_, _, c| c }
[[1, [2, 3]]].each { |_, (_, c)| p c }
{ a: 1 }.each_with_index { |(_, _), i| p i }
p({ a: 1, b: 2 }.map { |_, _| 7 })
l = ->(_, _, c) { c }
p l.call(1, 2, 3), l.(4, 5, 6)
pr = proc { |_, _, *r| r }
p pr.call(1, 2, 3, 4)
p m(1, 2, 3)
_, _, z = [1, 2, 3]
p z
p [3, 1].inject { |_, _| 5 }
p [1, 2].each_slice(2).map { |_, _| :s }
p [[1, 2]].map { |_, _| _ }
p [[1, 2, 3]].map { |_, *rest| [_, rest] }
def first(_, _) = _
p first(1, 2)
