def k(x)
  case x
  when 1 then
    "one"
  when
    2 then
    "two"
  when 3,
       4
    "more"
  end
end
p k(1), k(2), k(4), k(5)
