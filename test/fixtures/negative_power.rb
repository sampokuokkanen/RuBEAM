p 2 ** -1, 10 ** -2, (-2) ** -3, 2.0 ** -1
n = -2
p 10 ** n, 10 ** 2, 4.pow(-1), (10 ** n).to_f, 5 * 10 ** n
p 3.to_r, (2 ** -1).class
begin
  0 ** n
rescue ZeroDivisionError => e
  p e.message
end
