# ARGF: the lines of the files named in ARGV, or of standard input when it names none. The files are read when
# it's first asked (ARGV isn't emptied as they are).
class RuBEAM::Argf
  require "rubeam/holder"
  include RuBEAM::Holder

  def gets
    if ARGV.empty?
      line = @peeked || $stdin.gets
      @peeked = nil
      return line
    end
    @lines ||= ARGV.flat_map { |file| File.readlines(file) }
    line = @lines[@at ||= 0]
    @at += 1 if line
    line
  end

  def each_line
    return to_enum(:each_line) unless block_given?
    while line = gets
      yield line
    end
    self
  end

  def read = readlines.join
  def eof? = ARGV.empty? ? (@peeked ||= $stdin.gets).nil? : (@lines ||= ARGV.flat_map { |file| File.readlines(file) })[@at || 0].nil?
  def eof = eof?
  def to_s = "ARGF"
  def inspect = "ARGF"

  def readlines
    lines = []
    while line = gets
      lines << line
    end
    lines
  end

  def method_missing(name, *)
    raise NotImplementedError, "ARGF.#{name} isn't supported: gets, each_line, read, readlines and eof? are"
  end
end

ARGF = RuBEAM::Argf.new
