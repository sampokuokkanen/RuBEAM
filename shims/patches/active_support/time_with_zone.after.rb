
# RuBEAM: formatted from the UTC time and the zone's offset, with no Time of its own made for it (an index page
# writes one or two a row).
module ActiveSupport
  class TimeWithZone
    def strftime(format)
      format = format.gsub(/((?:\A|[^%])(?:%%)*)%Z/, "\\1#{zone}") if format.include?("%Z")
      utc.__strftime_at(utc_offset, format)
    end
  end
end
