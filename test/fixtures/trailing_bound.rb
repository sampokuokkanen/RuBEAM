# Parameters after an optional one or a splat, by how many arguments there are (interpreted too)
def f(a = 1, b); [a, b]; end
p f(7), f(7, 8)
def g(a, b = 2, *c, d); [a, b, c, d]; end
p g(1, 9), g(1, 2, 9), g(1, 2, 3, 4, 9)
p((begin; f(); rescue ArgumentError => e; e.message[0, 50]; end), (begin; f(1, 2, 3); rescue ArgumentError => e; e.message[0, 50]; end))
