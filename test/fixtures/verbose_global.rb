begin
  old, $VERBOSE = $VERBOSE, nil
  X = 1
ensure
  $VERBOSE = old
end
p X
def quiet
  old, $VERBOSE = $VERBOSE, nil
  yield
ensure
  $VERBOSE = old
end
p quiet { 3 }
p $VERBOSE
warn "one"
$VERBOSE = nil
warn "two"
p $VERBOSE
$VERBOSE = 5
p $VERBOSE
def names
  $VERBOSE, *rest = nil, 1, 2
  [rest, $VERBOSE]
end
p names
