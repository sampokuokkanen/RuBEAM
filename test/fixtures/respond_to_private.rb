def helper = 1
class W; def self.x = 1; def q = respond_to?(:helper, true); end
module Mo; end
p W.respond_to?(:helper), W.new.respond_to?(:helper), 5.respond_to?(:helper), W.new.respond_to?(:helper, true), Mo.respond_to?(:helper), W.new.q, "a".respond_to?(:helper)
