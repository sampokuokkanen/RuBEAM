# pp: Kernel#pp is RuBEAM's own. What's printed is `inspect`, in one line: a value isn't
# laid out over several when it's longer than the terminal is wide.
class PP
  def self.pp(obj, out = $stdout, width = 79)
    __no_printer unless equal?(PP)
    out << "#{obj.inspect}\n"
  end

  def self.singleline_pp(obj, out = $stdout) = out << obj.inspect

  # A printer writes into the String it's given, which here is a copy. A subclass may be
  # there to leave something out (google-apis-core's hides secrets), so it raises rather
  # than print an `inspect` that has it all.
  def initialize(*) = self.class.__no_printer

  def self.__no_printer
    raise NotImplementedError, "a PP printer of your own isn't supported in RuBEAM: use pretty_inspect, or build the String yourself"
  end

  class SingleLine < PP
  end
end

class Object
  def pretty_inspect = "#{inspect}\n"
end
