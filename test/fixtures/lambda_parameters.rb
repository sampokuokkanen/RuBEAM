ls = [-> { 1 }, ->(a) { a }, ->(a, b = 1) { a }, ->(*r) { r }, ->(a, k: 1) { a }, ->(a, k:) { a }, ->(**o) { o }, lambda { |x, y| x }]
ls.each { |l| p [l.arity, l.lambda?, l.parameters] }
