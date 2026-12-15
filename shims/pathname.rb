# `require "pathname"` for Corundum: path arithmetic on strings (no file system access).
class Pathname
  attr_reader :path

  def initialize(path)
    @path = path.to_s
  end

  def to_s = @path
  def to_path = @path
  def inspect = "#<Pathname:#{@path}>"
  def ==(other) = other.is_a?(Pathname) && other.path == @path
  def absolute? = @path.start_with?("/")
  def relative? = !absolute?
  def root? = @path == "/"
  def basename(ext = nil) = Pathname.new(ext ? __basename(@path).delete_suffix(ext) : __basename(@path))
  def dirname = Pathname.new(@path.include?("/") ? (@path.rindex("/").zero? ? "/" : @path[0, @path.rindex("/")]) : ".")
  def extname = (b = __basename(@path); i = b.rindex("."); i.nil? || i.zero? ? "" : b[i..])
  def join(*parts) = parts.reduce(self) { |a, b| a + b }

  def +(other)
    o = other.to_s
    Pathname.new(o.start_with?("/") ? o : (@path.end_with?("/") ? @path + o : "#{@path}/#{o}"))
  end

  def /(other) = self + other

  def each_filename
    @path.split("/").reject(&:empty?).each { |f| yield f }
    nil
  end

  def __basename(p) = p == "/" ? "/" : p.delete_suffix("/").split("/").last.to_s
end

module Kernel
  def Pathname(p) = Pathname.new(p)
end
