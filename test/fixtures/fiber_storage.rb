# a thread starts with a copy of the storage of the one that made it
Fiber[:a] = 1
Fiber[:list] = [1, 2]
Thread.current[:local] = 5
p Fiber[:a], Fiber[:list], Fiber[:none]
seen = Thread.new do
  before = [Fiber[:a], Fiber[:list], Thread.current[:local]]
  Fiber[:a] = 2
  Fiber[:b] = 3
  [before, Fiber[:a], Fiber[:b], Thread.new { [Fiber[:a], Fiber[:b]] }.value]
end.value
p seen, Fiber[:a], Fiber[:b]
Fiber[:a] = nil
p Fiber[:a], Thread.new { Fiber[:a] }.value
