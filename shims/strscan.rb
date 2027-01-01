# StringScanner (`strscan` is a C extension in CRuby). Positions are byte offsets.
# The scanner is a value: scanning methods update it in place (Swift-style),
# like any RuBEAM object with mutating methods.
class StringScanner
  class Error < StandardError; end
  # (the one whose methods these are: Namespaces decides `if StringScanner::Version < …` by it)
  Version = "3.2.1"

  attr_reader :string

  def initialize(string, *_opts)
    # (a SafeBuffer's text)
    @string = string.to_str
    @pos = 0
    @last = nil   # [start, finish, groups] of the last match, or nil
    @prev = 0     # position before the last match (unscan)
  end

  def pos = @pos
  def pointer = @pos
  def charpos = __native__(:StrScan, :charpos, @string, @pos)

  def pos=(n)
    n += __native__(:StrScan, :bytesize, @string) if n < 0
    raise RangeError, "index out of range" if n < 0 || n > __native__(:StrScan, :bytesize, @string)
    @pos = n
  end

  def pointer=(n)
    self.pos = n
  end

  def string=(s)
    @string = s
    @pos = 0
    @last = nil
  end

  def <<(s)
    @string = @string + s
    self
  end

  def concat(s) = self << s

  def eos? = @pos >= __native__(:StrScan, :bytesize, @string)
  def rest? = !eos?
  def rest = __native__(:StrScan, :slice, @string, @pos, __native__(:StrScan, :bytesize, @string) - @pos)
  def rest_size = __native__(:StrScan, :bytesize, @string) - @pos
  def beginning_of_line? = __native__(:StrScan, :bol?, @string, @pos)
  def bol? = beginning_of_line?

  def reset
    @pos = 0
    @last = nil
    self
  end

  def terminate
    @pos = __native__(:StrScan, :bytesize, @string)
    @last = nil
    self
  end

  # do_match(pattern, anchored, advance, return_string)
  def scan(pattern) = do_match(pattern, true, true, true)
  def skip(pattern) = do_match(pattern, true, true, false)
  def match?(pattern) = do_match(pattern, true, false, false)
  def check(pattern) = do_match(pattern, true, false, true)
  def scan_until(pattern) = do_match(pattern, false, true, true)
  def skip_until(pattern) = do_match(pattern, false, true, false)
  def exist?(pattern) = do_match(pattern, false, false, false)
  def check_until(pattern) = do_match(pattern, false, false, true)
  def search_full(pattern, advance, return_string) = do_match(pattern, false, advance, return_string)
  def scan_full(pattern, advance, return_string) = do_match(pattern, true, advance, return_string)

  def getch
    r = __native__(:StrScan, :getch, @string, @pos)
    if r.nil?
      @last = nil
      return nil
    end
    @prev = @pos
    @last = [@pos, @pos + r[1], [[@pos, r[1]]]]
    @pos += r[1]
    r[0]
  end

  def get_byte
    if eos?
      @last = nil
      return nil
    end
    @prev = @pos
    @last = [@pos, @pos + 1, [[@pos, 1]]]
    @pos += 1
    __native__(:StrScan, :slice, @string, @pos - 1, 1)
  end

  def scan_byte
    b = get_byte
    b&.ord
  end

  def peek(n) = __native__(:StrScan, :slice, @string, @pos, n)
  def peek_byte = eos? ? nil : peek(1).ord

  def unscan
    raise Error, "unscan failed: previous match record not exist" if @last.nil?
    @pos = @prev
    @last = nil
    self
  end

  def matched? = !@last.nil?
  def matched = @last && group(0)
  def matched_size = @last && @last[2][0][1]

  def pre_match
    return nil if @last.nil?
    __native__(:StrScan, :slice, @string, 0, @last[2][0][0])
  end

  def post_match
    return nil if @last.nil?
    g = @last[2][0]
    __native__(:StrScan, :slice, @string, g[0] + g[1], __native__(:StrScan, :bytesize, @string) - g[0] - g[1])
  end

  def [](i)
    return nil if @last.nil?
    i += @last[2].size if i < 0
    group(i)
  end

  def size = @last && @last[2].size
  def captures = @last && (1...@last[2].size).map { |i| group(i) }
  def values_at(*is) = @last && is.map { |i| self[i] }

  def inspect = __native__(:StrScan, :inspect, @string, @pos)

  private

  def group(i)
    g = @last[2][i]
    g && __native__(:StrScan, :slice, @string, g[0], g[1])
  end

  def do_match(pattern, anchored, advance, return_string)
    m = __native__(:StrScan, :match, @string, @pos, pattern, anchored)
    if m.nil?
      @last = nil
      return nil
    end
    @last = m
    start = @pos
    finish = m[1]
    if advance
      @prev = @pos
      @pos = finish
    end
    return_string ? __native__(:StrScan, :slice, @string, start, finish - start) : finish - start
  end
end
