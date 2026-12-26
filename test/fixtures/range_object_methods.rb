# what every object answers, on a range: about the range, not a list of it (one of
# 2**64 numbers would never end)
big = (-2**63..2**63 - 1).freeze
p big, big.class, big.include?(5), big.frozen?
p big.dup, big.clone, big.itself, big.then { |r| r.begin }
p big.eql?(-2**63..2**63 - 1), big.equal?(big), big.eql?(1..2), big != (1..2)
p big.instance_of?(Range), big.kind_of?(Enumerable), big.respond_to?(:each)
p big.tap { |r| p r.end }
p big.size, big.count, big.min, big.max, big.first, big.first(2), big.last, big.cover?(2**70)
p big.hash == (-2**63..2**63 - 1).hash, big.minmax, big.none?, big.any?, big.sum
p big.object_id.is_a?(Integer), big.inspect, "#{big}", big === 3, big.member?(4)
p big.public_send(:first), big.method(:begin).call
p big.step(2**62).to_a.size
p big.find { |x| x > -2**63 }, big.take(2), big.take_while { |x| x < -2**63 + 2 }
big.each { |x| break p(x) }
p (3..1).min, (3..1).max, (3..1).minmax, (3..1).none?, (1...1).max, (1..4).min { |a, b| b <=> a }, (1..4).max { |a, b| b <=> a }
p (1..3).freeze.map { |x| x * 2 }, (1..3).dup.to_a, ("a".."c").freeze
