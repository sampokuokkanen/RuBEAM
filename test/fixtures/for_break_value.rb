def first_even(xs) = (r = for x in xs do break x if x.even?; end; r)
p first_even([1, 4, 5]), first_even([1, 3])

def pair(xs)
  for x in xs
    next if x < 2
    while true
      break 7
    end
    break x, x * 2 if x > 2
  end
end
p pair([1, 2, 3]), pair([])

found = for a in [[1, 2], [3, 4]]
  n = for b in a
    break b * 10 if b == 3
  end
  break n if n.is_a?(Integer)
end
p found
p((for y in 1..3 do break if y == 2; end))
