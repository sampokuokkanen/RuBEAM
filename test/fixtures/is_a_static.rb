# is_a? / kind_of? / case with classes known at compile time
class Title < String; end
class Rows < Array; end
module Named; end
class Animal; include Named; end
class Dog < Animal; end
class Puppy < Dog; end
class Other; end

def kinds(x)
  [x.is_a?(String), x.kind_of?(Array), x.is_a?(Integer), x.is_a?(Float), x.is_a?(Numeric), x.is_a?(NilClass),
   x.is_a?(Proc), x.is_a?(Symbol), x.is_a?(Hash), x.is_a?(Animal), x.is_a?(Dog), x.is_a?(Named), x.is_a?(Object),
   x.is_a?(Comparable)].map { |b| b ? 1 : 0 }.join
end

def which(x)
  case x
  when String then "String"
  when Array then "Array"
  when Integer then "Integer"
  when Numeric then "Numeric"
  when nil then "nil"
  when Dog then "Dog"
  when Animal then "Animal"
  when Proc then "Proc"
  else "?"
  end
end

things = [Title.new("a"), "a", Rows.new, [1], 1, 1.5, 2**80, Float::INFINITY, nil, true, :a, {a: 1}, -> { 1 },
          Animal.new, Dog.new, Puppy.new, Other.new, 1..2, Dog, "\xff".b]
things.each { |t| puts "#{t.class} #{kinds(t)} #{which(t)}" }
