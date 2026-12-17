fact = ->(n) { n < 2 ? 1 : n * fact.call(n - 1) }
p fact.call(5)
query = lambda { |v|
  case v
  when Array then v.any?(&query)
  when Hash then v.values.any?(&query)
  when Symbol then true
  end
}
p query.call({ a: ["x", { b: "y" }] }), query.call([1, { c: [:z] }])
class Walk
  def flat(tree)
    walk = proc { |t| t.is_a?(Array) ? t.flat_map(&walk) : [t] }
    walk.call(tree)
  end
end
p Walk.new.flat([1, [2, [3]]])
