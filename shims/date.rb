# `require "date"` for RuBEAM (the date gem is a C extension). A Date is a
# Julian Day Number; the calendar math is native (RuBEAM::Native::Time, OTP
# :calendar, proleptic Gregorian). DateTime adds a time of day and a UTC offset.
require "time"

class Date
  include Comparable

  class Error < ArgumentError; end

  MONTHNAMES = [nil, "January", "February", "March", "April", "May", "June", "July",
                "August", "September", "October", "November", "December"].freeze
  ABBR_MONTHNAMES = [nil, "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].freeze
  DAYNAMES = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"].freeze
  ABBR_DAYNAMES = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].freeze
  ITALY = 2299161
  ENGLAND = 2361222
  GREGORIAN = -Float::INFINITY
  JULIAN = Float::INFINITY

  attr_reader :jd

  def initialize(year = -4712, month = 1, day = 1, start = ITALY)
    jd = __native__(:Time, :jd_from_civil, year, month, day)
    raise Date::Error, "invalid date" if jd.nil?

    @jd = jd
    # only for inspect (the calendar is always proleptic Gregorian)
    @__start = start unless start == ITALY
  end

  def self.civil(year = -4712, month = 1, day = 1, start = ITALY) = new(year, month, day, start)

  def self.jd(jd = 0, start = ITALY)
    y, m, d = __native__(:Time, :civil_from_jd, jd)
    new(y, m, d, start)
  end

  def self.ordinal(year = -4712, yday = 1, _start = ITALY) = jd(new(year, 1, 1).jd + yday - 1)
  def self.today(_start = ITALY) = jd(__native__(:Time, :today_jd))

  def self.valid_civil?(y, m, d, _start = ITALY) = !__native__(:Time, :jd_from_civil, y, m, d).nil?
  def self.valid_date?(y, m, d, start = ITALY) = valid_civil?(y, m, d, start)
  def self.leap?(y) = __native__(:Time, :leap?, y)
  def self.gregorian_leap?(y) = leap?(y)

  def self.__month(name)
    i = ABBR_MONTHNAMES.index { |n| n && n.downcase == name[0, 3].downcase }
    raise Date::Error, "invalid date" if i.nil?

    i
  end

  # The formats Date.parse sees in practice: ISO 8601 (with or without a time),
  # 2024/01/02, 20240102, "2 Jan 2024", "Jan 2, 2024", "Tue, 02 Jan 2024".
  def self.__parse_ymd(str)
    s = str.to_s.strip
    if (m = s.match(/(-?\d{4})-(\d{1,2})-(\d{1,2})/))
      [m[1].to_i, m[2].to_i, m[3].to_i]
    elsif (m = s.match(/\A(\d{4})\/(\d{1,2})\/(\d{1,2})/))
      [m[1].to_i, m[2].to_i, m[3].to_i]
    elsif (m = s.match(/\A(\d{4})(\d{2})(\d{2})(?:T|\z)/))
      [m[1].to_i, m[2].to_i, m[3].to_i]
    elsif (m = s.match(/(\d{1,2})(?:st|nd|rd|th)?[\s-]+([A-Za-z]{3,})\.?[\s-]+(\d{4})/))
      [m[3].to_i, __month(m[2]), m[1].to_i]
    elsif (m = s.match(/([A-Za-z]{3,})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})/))
      [m[3].to_i, __month(m[1]), m[2].to_i]
    elsif (m = s.match(/\A(\d{1,2})\/(\d{1,2})\/(\d{4})/))
      [m[3].to_i, m[2].to_i, m[1].to_i]
    else
      raise Date::Error, "invalid date"
    end
  end

  def self.parse(str = "-4712-01-01", _comp = true, _start = ITALY, limit: 128)
    y, m, d = __parse_ymd(str)
    new(y, m, d)
  end

  def self.iso8601(str = "-4712-01-01", start = ITALY, limit: 128)
    m = str.to_s.match(/\A\s*(-?\d{4})-?(\d{2})-?(\d{2})/)
    raise Date::Error, "invalid date" if m.nil?

    new(m[1].to_i, m[2].to_i, m[3].to_i, start)
  end

  def self.strptime(str = "-4712-01-01", fmt = "%F", _start = ITALY)
    if fmt == "%F" || fmt == "%Y-%m-%d"
      iso8601(str)
    elsif fmt == "%d/%m/%Y" && (m = str.match(/\A(\d{1,2})\/(\d{1,2})\/(\d{4})\z/))
      new(m[3].to_i, m[2].to_i, m[1].to_i)
    elsif fmt == "%m/%d/%Y" && (m = str.match(/\A(\d{1,2})\/(\d{1,2})\/(\d{4})\z/))
      new(m[3].to_i, m[1].to_i, m[2].to_i)
    else
      parse(str)
    end
  end

  ZONE_OFFSETS = {
    "utc" => 0, "gmt" => 0, "z" => 0, "ut" => 0,
    "est" => -5 * 3600, "edt" => -4 * 3600, "cst" => -6 * 3600, "cdt" => -5 * 3600,
    "mst" => -7 * 3600, "mdt" => -6 * 3600, "pst" => -8 * 3600, "pdt" => -7 * 3600,
    "jst" => 9 * 3600, "cet" => 3600, "cest" => 2 * 3600, "bst" => 3600, "ist" => 19800
  }.freeze

  # The fields Date._parse finds in the common formats (ISO 8601, RFC 2822,
  # "2024-05-05 10:00 PM", …), in CRuby's key order
  def self._parse(str, _comp = true)
    s = str.to_s
    h = {}
    if (m = s.match(/\b(sun|mon|tue|wed|thu|fri|sat)[a-z]*\b/i))
      h[:wday] = %w[sun mon tue wed thu fri sat].index(m[1].downcase)
    end
    t = s.match(/(\d{1,2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?(?:\s*([ap])\.?m\.?(?![a-z]))?(?:\s*(z\b|[+-]\d{1,2}(?::?\d{2})?|[a-z]{2,4}\b))?/i)
    if t
      hour = t[1].to_i
      if t[5]
        hour %= 12
        hour += 12 if t[5].downcase == "p"
      end
      zone = t[6]
      zone = nil if zone && ZONE_OFFSETS[zone.downcase].nil? && !zone.match?(/\A[+-]/)
      h[:zone] = zone if zone
      h[:hour] = hour
      h[:min] = t[2].to_i
      h[:sec] = t[3].to_i if t[3]
      h[:sec_fraction] = Rational(t[4].to_i, 10**t[4].size) if t[4]
    end
    begin
      y, mo, d = __parse_ymd(s)
      h[:year] = y
      h[:mon] = mo
      h[:mday] = d
    rescue Date::Error
    end
    h[:offset] = __zone_offset(h[:zone]) if h[:zone]
    h
  end

  def self.__zone_offset(zone)
    z = zone.downcase
    return ZONE_OFFSETS[z] if ZONE_OFFSETS.key?(z)
    m = z.match(/\A([+-])(\d{1,2}):?(\d{2})?\z/)
    return nil unless m
    (m[1] == "-" ? -1 : 1) * (m[2].to_i * 3600 + m[3].to_i * 60)
  end

  def __civil = __native__(:Time, :civil_from_jd, @jd)
  def year = __civil[0]
  def month = __civil[1]
  def mon = month
  def day = __civil[2]
  def mday = day
  def wday = __native__(:Time, :wday, @jd)
  def yday = __native__(:Time, :yday, @jd)
  def cwday = wday == 0 ? 7 : wday
  def cweek = __native__(:Time, :cweek, @jd)[1]
  def cwyear = __native__(:Time, :cweek, @jd)[0]
  def ajd = @jd
  def mjd = @jd - 2400001
  def ld = @jd - 2299160
  def start = (@__start || ITALY).to_f
  def leap? = Date.leap?(year)
  def gregorian? = true
  def julian? = false
  def infinite? = false

  # calendar reform day: dates are always proleptic Gregorian here, so these
  # only carry the start value along
  def new_start(s = ITALY) = self.class.jd(@jd, s)
  def gregorian = new_start(GREGORIAN)
  def julian = new_start(JULIAN)
  def italy = new_start(ITALY)
  def england = new_start(ENGLAND)

  def sunday? = wday == 0
  def monday? = wday == 1
  def tuesday? = wday == 2
  def wednesday? = wday == 3
  def thursday? = wday == 4
  def friday? = wday == 5
  def saturday? = wday == 6

  def +(n) = self.class.jd(@jd + n.to_i, start)

  def -(other)
    case other
    when Date then @jd - other.jd
    when Numeric then self + -other
    else raise TypeError, "expected numeric or date"
    end
  end

  # n months later, clamped to the month's last day (Jan 31 >> 1 = Feb 29)
  def >>(n)
    total = year * 12 + (month - 1) + n.to_i
    y = total.div(12)
    m = total % 12 + 1
    d = [day, __native__(:Time, :days_in_month, y, m)].min
    self.class.new(y, m, d)
  end

  def <<(n) = self >> -n

  def next_day(n = 1) = self + n
  def prev_day(n = 1) = self - n
  def next_month(n = 1) = self >> n
  def prev_month(n = 1) = self << n
  def next_year(n = 1) = self >> (n * 12)
  def prev_year(n = 1) = self << (n * 12)
  def succ = next_day
  def next = next_day

  def <=>(other)
    case other
    when Date then @jd <=> other.jd
    when Numeric then @jd <=> other
    end
  end

  def ==(other) = other.is_a?(Date) && (self <=> other) == 0
  def eql?(other) = other.is_a?(Date) && self.class == other.class && @jd == other.jd
  def ===(other) = self == other
  def hash = @jd.hash

  def step(limit, by = 1)
    out = []
    d = self
    if by > 0
      while d <= limit
        out << d
        d += by
      end
    else
      while d >= limit
        out << d
        d += by
      end
    end
    return out unless block_given?

    out.each { |x| yield x }
    self
  end

  def upto(max, &block) = step(max, 1, &block)
  def downto(min, &block) = step(min, -1, &block)

  def strftime(fmt = "%F") = __native__(:Time, :strftime, __native__(:Time, :jd_to_ns, @jd), 0, false, "+00:00", fmt.to_s)

  def to_s = format("%.4d-%02d-%02d", year, month, day)
  def iso8601 = to_s
  def xmlschema = to_s
  def rfc3339 = strftime("%FT%T+00:00")
  def jisx0301 = to_s
  def httpdate = strftime("%a, %d %b %Y %T GMT")
  def rfc2822 = strftime("%a, %-d %b %Y %T +0000")
  def rfc822 = rfc2822
  def ctime = strftime("%a %b %e %T %Y")
  def asctime = ctime
  def inspect
    st = start
    st = st.infinite? ? (st < 0 ? "-Inf" : "Inf") : st.to_i
    "#<#{self.class}: #{self} ((#{@jd}j,0s,0n),+0s,#{st}j)>"
  end

  def to_date = Date.jd(@jd)
  def to_time = Time.local(year, month, day)
  def to_datetime = DateTime.new(year, month, day)

  def deconstruct_keys(_keys) = { year: year, month: month, day: day, yday: yday, wday: wday }
end

class DateTime < Date
  attr_reader :__sec, :__off

  def initialize(year = -4712, month = 1, day = 1, hour = 0, minute = 0, second = 0, offset = 0, start = ITALY)
    super(year, month, day, start)
    @__sec = hour * 3600 + minute * 60 + second
    @__off = offset.is_a?(String) ? Time.__zone_offset(offset) : (offset * 86400).to_i
  end

  def self.civil(*args) = new(*args)

  def self.now(_start = ITALY)
    t = Time.now
    new(t.year, t.month, t.day, t.hour, t.min, t.sec, t.utc_offset / 86400.0)
  end

  def self.parse(str = "-4712-01-01T00:00:00+00:00", _comp = true, _start = ITALY, limit: 128)
    y, m, d = Date.__parse_ymd(str)
    h = mi = s = 0
    if (tm = str.match(/(\d{1,2}):(\d{2})(?::(\d{2}))?/))
      h = tm[1].to_i
      mi = tm[2].to_i
      s = tm[3].to_i
    end
    off = (z = str.match(/(Z|[+-]\d{2}:?\d{2})\s*\z/)) ? (z[1] == "Z" ? 0 : Time.__zone_offset(z[1])) : 0
    new(y, m, d, h, mi, s, off / 86400.0)
  end

  def self.iso8601(str = "-4712-01-01T00:00:00+00:00", start = ITALY, limit: 128) = parse(str)

  # (`Mon, 01 Jan 2024 10:00:00 +0900`, as Time reads it. An HTTP date has its zone as GMT)
  def self.rfc2822(str = "Mon, 1 Jan -4712 00:00:00 +0000", _start = ITALY, limit: 128)
    ns, off = __native__(:Time, :parse_rfc2822, str) if str.is_a?(String)
    __of_epoch(str, ns, off)
  end

  def self.rfc822(str = "Mon, 1 Jan -4712 00:00:00 +0000", _start = ITALY, limit: 128) = rfc2822(str)

  def self.httpdate(str = "Mon, 01 Jan -4712 00:00:00 GMT", _start = ITALY, limit: 128)
    __of_epoch(str, str.is_a?(String) ? __native__(:Time, :parse_httpdate, str) : nil, 0)
  end

  # (a 30th of February comes back as a day in March: no date)
  def self.__of_epoch(str, ns, off)
    d = ns && __at(ns.div(1_000_000_000), off)
    raise Date::Error, "invalid date" unless d && str[/\d+/].to_i == d.day
    d
  end

  def hour = @__sec / 3600
  def minute = @__sec % 3600 / 60
  def min = minute
  def second = @__sec % 60
  def sec = second
  def offset = @__off / 86400.0
  def zone = __native__(:Time, :offset, @__off, 1)
  def new_offset(off = 0) = DateTime.__at(__epoch, off.is_a?(String) ? Time.__zone_offset(off) : (off * 86400).to_i)

  def __epoch = (jd - 2440588) * 86400 + @__sec - @__off

  def self.__at(epoch, off)
    local = epoch + off
    days = local.div(86400)
    secs = local % 86400
    y, m, d = __native__(:Time, :civil_from_jd, days + 2440588)
    new(y, m, d, secs / 3600, secs % 3600 / 60, secs % 60, off / 86400.0)
  end

  def +(n)
    return DateTime.__at(__epoch + (n * 86400).round, @__off) if n.is_a?(Float)

    DateTime.__at(__epoch + n.to_i * 86400, @__off)
  end

  def <=>(other) = other.is_a?(DateTime) ? __epoch <=> other.__epoch : super
  def ==(other) = other.is_a?(DateTime) && __epoch == other.__epoch

  def strftime(fmt = "%FT%T%:z") = __native__(:Time, :strftime, (jd - 2440588) * 86400 * 1_000_000_000 + @__sec * 1_000_000_000, 0, false, zone, fmt.to_s.gsub("%z", zone.delete(":")).gsub("%:z", zone))
  def to_s = strftime("%FT%T%:z")
  def iso8601(_n = 0) = to_s
  def xmlschema = to_s
  def rfc3339 = to_s
  def inspect = "#<DateTime: #{self} ((#{__epoch.div(86400) + 2440588}j,#{__epoch % 86400}s,0n),#{@__off >= 0 ? "+" : "-"}#{@__off.abs}s,2299161j)>"
  def to_date = Date.new(year, month, day)
  def to_time = Time.at(__epoch)
  def to_datetime = self
end

class Time
  def to_date = Date.new(year, month, day)
  def to_datetime = DateTime.new(year, month, day, hour, min, sec, utc_offset / 86400.0)
end
