# The directives most formats are made of, over dates with every month, leap days, zones and years
times = [0, 1, 951782399, 951782400, 1709251199, 1709164800, 1767225599, 1767225600, 4102444800, 13574563200, 253402300799, 253402300800, -1, -86400 * 366, 1e9.to_i]
times += (0..26).map { |i| 1_700_000_000 + i * 86_400 * 17 + i * 3_601 }
formats = ["%Y-%m-%d", "%Y-%m-%d %H:%M:%S", "%B %d, %Y", "%b %-d %a", "%A %I:%M %p", "%F %T %R", "%y%m%d", "%-m/%-d/%Y %-I:%M %p %-H", "%d. %é %Y", "100%% %d", "%e %j %z %L %-y", "%-Y", "%5d", "no directive", ""]
times.each do |t|
  [Time.at(t).utc, Time.at(t).getlocal(19_800), Time.at(t).getlocal(-34_200), Time.at(t).getlocal(1)].each do |time|
    puts formats.map { |f| time.strftime(f) }.join("|")
  end
end
puts Time.at(0).utc.strftime("%Z %Y")
puts Time.at(5, 123_456_789, :nsec).utc.strftime("%S %N"), Time.at(Rational(1, 3)).utc.strftime("%S %12N")
[0, 1_700_000_000].each do |t|
  ["%", "%Y-%", "%-", "%5", "a%:"].each do |f|
    puts Time.at(t).utc.strftime(f)
  rescue ArgumentError => e
    puts e.message
  end
end
