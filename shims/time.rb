# Time (core) and `require "time"` (httpdate, rfc2822, iso8601, parse), for
# RuBEAM. A Time is epoch nanoseconds, a UTC offset in seconds and whether it
# is UTC (a Rational of nanoseconds, when Time.at got a finer one); the calendar math is native (RuBEAM::Native::Time, OTP :calendar).
# Like everything in RuBEAM it's a value: `t.utc` rebinds t.
class Time
  include Comparable

  attr_reader :__ns, :__off

  def initialize(*args, **opts)
    if args.empty?
      @__ns = __native__(:Time, :now_ns)
      @__off = __native__(:Time, :local_offset, @__ns / 1_000_000_000)
      @__utc = false
    else
      if args.size == 1 && args[0].is_a?(String)
        # (what a database column holds: no zone, every field in range)
        ns = __native__(:Time, :parse_plain, args[0], opts[:precision] || 9)
        if ns
          zone = opts[:in]
          @__off = zone.nil? ? __native__(:Time, :local_offset, ns.div(1_000_000_000)) : Time.__zone_offset(zone)
          @__ns = ns - @__off * 1_000_000_000
          @__utc = zone == "UTC" || zone == "Z" || zone == "-00:00"
          return
        end
        args = Time.__string_args(args[0], opts[:precision] || 9)
      end
      y, mo, d, h, mi, s, zone = args
      raise ArgumentError, "timezone argument given as positional and keyword arguments" if args.size == 7 && zone && opts[:in] && !args[7]
      zone ||= opts[:in]
      mo = Time.__month(mo || 1)
      off = zone.nil? ? nil : Time.__zone_offset(zone)
      s, frac = Time.__split_sec(s || 0)
      if off.nil?
        guess = __native__(:Time, :from_civil, y, mo, d || 1, h || 0, mi || 0, s, 0)
        off = __native__(:Time, :local_offset, guess / 1_000_000_000)
      end
      @__ns = __native__(:Time, :from_civil, y, mo, d || 1, h || 0, mi || 0, s, off) + frac
      @__off = off
      @__utc = zone == "UTC" || zone == "Z" || zone == "-00:00"
    end
  end

  # what Time.new reads from a string: "2024-01-02 03:04:05.678 +09:00"
  def self.__string_args(str, precision)
    return [str.to_i] if str.match?(/\A\d{4,}\z/)
    if (y = str.match(/\A(\d{1,3})(?!\d)/))
      raise ArgumentError, "year must be 4 or more digits: #{y[1]}"
    end
    m = str.match(/\A(\d{4,})-(\d\d)-(\d\d)[ T](\d\d):(\d\d):(\d\d)(?:\.(\d+))?(?: ?(\S+))?\z/)
    if m.nil?
      raise ArgumentError, "no time information" if str.match?(/\A\d{4,}-\d\d(-\d\d)?\z/)
      if (t = str.match(/\A\d{4,}-\d\d-\d\d[ T](\d\d:\d\d)\z/))
        raise ArgumentError, "missing sec part: #{t[1]}"
      end
      raise ArgumentError, "can't parse: #{str.inspect}"
    end
    mo, d, h, mi, s = m[2].to_i, m[3].to_i, m[4].to_i, m[5].to_i, m[6].to_i
    raise ArgumentError, "mon out of range" if mo < 1 || mo > 12
    raise ArgumentError, "mday out of range" if d < 1 || d > 31
    raise ArgumentError, "hour out of range" if h > 24 || (h == 24 && (mi > 0 || s > 0))
    raise ArgumentError, "min out of range" if mi > 59
    raise ArgumentError, "sec out of range" if s > 60
    s += Rational(m[7][0, precision].to_i, 10**[m[7].size, precision].min) if m[7]
    # (a zone in the string wins over `in:`)
    [m[1].to_i, mo, d, h, mi, s, m[8], true]
  end

  # (made whole, as Time.at and Time.now make one: without `initialize`)
  def self.__raw(ns, off) = __native__(:Time, :build, @__blank ||= allocate, ns, off)

  def self.__local(ns) = __raw(ns, __native__(:Time, :local_offset, ns.div(1_000_000_000)))

  def self.now = __local(__native__(:Time, :now_ns))

  def self.at(sec, sub = nil, unit = :microsecond)
    ns = if sec.is_a?(Time)
      sec.__ns
    elsif sec.is_a?(Float)
      __native__(:Time, :float_ns, sec)
    else
      ns = sec * 1_000_000_000
      ns = ns.to_r unless ns.is_a?(Integer)
      ns.is_a?(Integer) || ns.denominator != 1 ? ns : ns.numerator
    end
    if sub
      ns += case unit
            when :millisecond then (sub * 1_000_000).round
            when :microsecond, :usec then (sub * 1000).round
            when :nanosecond, :nsec then sub.round
            else (sub * 1000).round
            end
    end
    __local(ns)
  end

  def self.utc(*args)
    return utc(*__civil_args(args)) if args.size == 10
    __utc(*args)
  end

  # (nil is as good as not given: Rails passes it for a date without a time)
  def self.__utc(y, mo = nil, d = nil, h = nil, mi = nil, s = nil, usec = nil)
    s, frac = __split_sec(s || 0)
    __raw(__native__(:Time, :from_civil, y, __month(mo || 1), d || 1, h || 0, mi || 0, s, 0) + frac + ((usec || 0) * 1000).round, nil)
  end

  # whole seconds and the nanoseconds past them (Integer, Float or Rational seconds)
  def self.__split_sec(s)
    s = s.to_i if s.is_a?(String)
    return [s, 0] if s.is_a?(Integer)
    whole = s.floor
    [whole, ((s - whole) * 1_000_000_000).round]
  end

  def self.gm(*args) = utc(*args)
  def self.local(*args) = new(*__civil_args(args))
  def self.mktime(*args) = local(*args)

  # the 10-argument form of Time.local/utc (Time#to_a order):
  # sec, min, hour, day, month, year, wday, yday, isdst, zone
  def self.__civil_args(args)
    return args unless args.size == 10
    sec, min, hour, day, month, year = args
    [year, month, day, hour, min, sec]
  end

  def self.__month(mo)
    raise ArgumentError, "mon out of range" if mo.is_a?(Integer) && (mo < 1 || mo > 12)
    return mo if mo.is_a?(Integer)
    names = %w[jan feb mar apr may jun jul aug sep oct nov dec]
    i = names.index(mo.to_s.downcase[0, 3])
    i.nil? ? mo.to_i : i + 1
  end

  def self.__zone_offset(zone)
    return zone if zone.is_a?(Integer)
    z = zone.to_s
    return 0 if z == "UTC" || z == "Z"
    m = z.match(/\A([+-])(\d\d):?(\d\d)\z/)
    raise ArgumentError, "\"+HH:MM\", \"-HH:MM\", \"UTC\" or \"A\"..\"I\",\"K\"..\"Z\" expected for utc_offset: #{z}" if m.nil?
    (m[1] == "-" ? -1 : 1) * (m[2].to_i * 3600 + m[3].to_i * 60)
  end

  # --- require "time" ---

  def self.httpdate(str)
    ns = __native__(:Time, :parse_httpdate, str.to_s)
    raise ArgumentError, "not RFC 2616 compliant date: #{str.inspect}" if ns.nil?
    __raw(ns, nil)
  end

  def self.rfc2822(str)
    r = __native__(:Time, :parse_rfc2822, str.to_s)
    raise ArgumentError, "not RFC 2822 compliant date: #{str.inspect}" if r.nil?
    ns, off = r
    off == 0 ? __raw(ns, nil).localtime : __raw(ns, off)
  end

  def self.rfc822(str) = rfc2822(str)

  def self.iso8601(str)
    r = __native__(:Time, :parse_iso8601, str.to_s)
    raise ArgumentError, "invalid xmlschema format: #{str.inspect}" if r.nil?
    ns, off = r
    if off.nil?
      __local(ns)
    elsif off == 0 && str.to_s.strip.end_with?("Z", "z")
      __raw(ns, nil)
    else
      __raw(ns, off)
    end
  end

  def self.xmlschema(str) = iso8601(str)

  def self.parse(str)
    s = str.to_s
    r = __native__(:Time, :parse_iso8601, s)
    return iso8601(s) unless r.nil?
    r = __native__(:Time, :parse_rfc2822, s)
    return rfc2822(s) unless r.nil?
    ns = __native__(:Time, :parse_httpdate, s)
    return __raw(ns, nil).localtime unless ns.nil?
    raise ArgumentError, "no time information in #{str.inspect}"
  end

  # --- fields ---

  def __civil = __native__(:Time, :civil, @__ns.floor, @__off)
  def year = __civil[0]
  def month = __civil[1]
  def mon = month
  def day = __civil[2]
  def mday = day
  def hour = __civil[3]
  def min = __civil[4]
  def sec = __civil[5]
  def wday = __civil[6]
  def yday = __civil[7]
  def usec = nsec / 1000
  def nsec = @__ns.floor % 1_000_000_000

  def subsec
    ns = @__ns % 1_000_000_000
    ns == 0 ? 0 : Rational(ns, 1_000_000_000)
  end

  def to_r = Rational(@__ns, 1_000_000_000)
  def to_i = @__ns.div(1_000_000_000)
  def tv_sec = to_i
  def to_f = @__ns / 1_000_000_000.0
  def to_a = [sec, min, hour, day, month, year, wday, yday, false, zone]
  def utc? = @__utc
  def gmt? = @__utc
  def utc_offset = @__off
  def gmt_offset = @__off
  def gmtoff = @__off
  def zone = @__utc ? "UTC" : __native__(:Time, :local_zone)
  def sunday? = wday == 0
  def monday? = wday == 1
  def tuesday? = wday == 2
  def wednesday? = wday == 3
  def thursday? = wday == 4
  def friday? = wday == 5
  def saturday? = wday == 6
  def tv_usec = usec
  def tv_nsec = nsec
  def to_time = self
  def dst? = false
  def isdst = false
  def ctime = strftime("%a %b %e %H:%M:%S %Y")
  def asctime = ctime

  # --- conversions (utc/localtime rebind the receiver, as Ruby mutates it) ---

  def utc
    @__off = 0
    @__utc = true
    self
  end

  def gmtime = utc

  def localtime(offset = nil)
    @__off = offset.nil? ? __native__(:Time, :local_offset, to_i) : Time.__zone_offset(offset)
    @__utc = false
    self
  end

  def getutc = Time.__raw(@__ns, nil)
  def getgm = getutc
  def getlocal(offset = nil) = offset.nil? ? Time.__local(@__ns) : Time.__raw(@__ns, Time.__zone_offset(offset))

  # --- arithmetic and comparison ---

  def +(sec)
    raise TypeError, "time + time?" if sec.is_a?(Time)
    Time.__raw(@__ns + (sec * 1_000_000_000).round, @__utc ? nil : @__off)
  end

  def -(other)
    if other.is_a?(Time)
      (@__ns - other.__ns) / 1_000_000_000.0
    else
      Time.__raw(@__ns - (other * 1_000_000_000).round, @__utc ? nil : @__off)
    end
  end

  def <=>(other) = other.is_a?(Time) ? @__ns <=> other.__ns : nil
  def ==(other) = other.is_a?(Time) && @__ns == other.__ns
  def eql?(other) = self == other
  def hash = @__ns.hash
  def succ = self + 1

  def round(digits = 0)
    unit = 10**(9 - digits)
    # (Integers' own way first; a Rational is a half of a nanosecond exactly)
    half = @__ns.is_a?(Integer) ? unit / 2 : Rational(unit, 2)
    Time.__raw((@__ns + half).div(unit) * unit, @__utc ? nil : @__off)
  end

  def floor(digits = 0)
    unit = 10**(9 - digits)
    Time.__raw(@__ns.div(unit) * unit, @__utc ? nil : @__off)
  end

  def ceil(digits = 0)
    unit = 10**(9 - digits)
    Time.__raw(-(-@__ns).div(unit) * unit, @__utc ? nil : @__off)
  end

  # --- formatting ---

  def strftime(fmt)
    return __native__(:Time, :strftime, @__ns, @__off, @__utc, zone, fmt.to_s) if @__ns.is_a?(Integer)

    __native__(:Time, :strftime_exact, @__ns.numerator, @__ns.denominator, @__off, @__utc, zone, fmt.to_s)
  end

  # `getlocal(offset).strftime(fmt)` (ActiveSupport::TimeWithZone's)
  def __strftime_at(offset, fmt)
    return getlocal(offset).strftime(fmt) unless @__ns.is_a?(Integer) && offset.is_a?(Integer)
    __native__(:Time, :strftime, @__ns, offset, false, nil, fmt.to_s)
  end

  def to_s = @__utc ? strftime("%Y-%m-%d %H:%M:%S UTC") : strftime("%Y-%m-%d %H:%M:%S %z")

  def inspect
    frac = nsec
    base = strftime("%Y-%m-%d %H:%M:%S")
    if !@__ns.is_a?(Integer)
      base = "#{base} #{subsec}"
    elsif frac != 0
      digits = format("%09d", frac).sub(/0+\z/, "")
      base = "#{base}.#{digits}"
    end
    @__utc ? "#{base} UTC" : "#{base} #{strftime('%z')}"
  end

  def httpdate = getutc.strftime("%a, %d %b %Y %H:%M:%S GMT")
  def rfc2822 = strftime("%a, %d %b %Y %H:%M:%S ") + (@__utc ? "-0000" : strftime("%z"))
  def rfc822 = rfc2822

  def iso8601(digits = 0)
    return __native__(:Time, :iso8601, @__ns.floor, @__off, @__utc, digits) if @__ns > 0 && digits.is_a?(Integer) && digits.between?(0, 9)

    frac = digits > 0 ? "." + format("%09d", nsec)[0, digits] : ""
    strftime("%Y-%m-%dT%H:%M:%S") + frac + (@__utc ? "Z" : strftime("%:z"))
  end

  def xmlschema(digits = 0) = iso8601(digits)
end

# (to the second: what the VM says of a file)
class File
  def self.mtime(path) = Time.at(__native__(:Files, :mtime, path.to_s))
end
