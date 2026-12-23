# String#split with groups: what they captured goes between the pieces
p "1bc2".split(/b(c)/), "a, b;c".split(/\s*([,;])\s*/), "abc".split(/(b)|(x)/), "a1b2".split(/(\d)/)
p "1,2,3".split(/(,)/, 2), "1,2,,".split(/(,)/), "1,2,,".split(/(,)/, -1), "abc".split(/()/), "".split(/(,)/)
p ",a".split(/(,)/), "2026-12-23".split(/(?<sep>-)/), "a b".split(/(?: )/), "é1ü".split(/(\d)/)
