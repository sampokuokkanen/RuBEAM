# Time.at a Rational: what is finer than a nanosecond is kept
[Rational(1, 3), Rational(-1, 3), Rational(1, 2), Rational(5, 2 * 10**9), Rational(-11, 2)].each do |r|
  t = Time.at(r).utc
  p t, t.to_r, t.subsec, t.nsec, t.usec, t.to_i, t.to_f, t.to_s, t.year, t.sec, t.iso8601(3)
  p t.round, t.round(9).to_r, t.round(3).to_r, t.floor(9).to_r, t.ceil(9).to_r, t.floor.to_r, t.ceil.to_r
  p t == Time.at(r), t == Time.at(r.floor(9)), t.hash == Time.at(r).hash, t - Time.at(0), (t + 1).to_r, t <=> Time.at(0), t.getlocal("+09:00").to_s
end
[Rational(1, 3), Rational(-1, 3), Rational(2, 3), Rational(1, 10**12), 1].each do |r|
  p Time.at(r).utc.strftime("%N %3N %9N %12N %24N %L %15L")
end
