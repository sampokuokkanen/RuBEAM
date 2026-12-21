# `require "pathname"` for Corundum: path arithmetic on strings, and the file
# system through File and Dir (Rails::Paths asks `exist?`, `glob`, `realpath`).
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

  def hash = @path.hash
  def eql?(other) = self == other
  def <=>(other) = other.is_a?(Pathname) ? @path <=> other.path : nil
  def parent = self + ".."
  def sub_ext(ext) = Pathname.new(@path.delete_suffix(extname) + ext)

  # "a/./b/../c" -> "a/c", without the file system
  def cleanpath
    abs = absolute?
    out = []
    @path.split("/").each do |part|
      next if part.empty? || part == "."
      if part == ".." && !out.empty? && out.last != ".."
        out.pop
      elsif part != ".." || !abs
        out << part
      end
    end
    s = out.join("/")
    Pathname.new(abs ? "/#{s}" : (s.empty? ? "." : s))
  end

  def relative_path_from(base)
    from = Pathname.new(base.to_s).cleanpath.to_s.split("/").reject(&:empty?)
    to = cleanpath.to_s.split("/").reject(&:empty?)
    from, to = from.drop(1), to.drop(1) while !from.empty? && !to.empty? && from.first == to.first
    parts = [".."] * from.size + to
    Pathname.new(parts.empty? ? "." : parts.join("/"))
  end

  def exist? = File.exist?(@path)
  def file? = File.file?(@path)
  def directory? = File.directory?(@path)
  def readable? = File.readable?(@path)
  def writable? = File.writable?(@path)
  def symlink? = File.symlink?(@path)
  def size = File.size(@path)
  def zero? = File.zero?(@path)
  def empty? = directory? ? Dir.children(@path).empty? : File.zero?(@path)
  def mtime = File.mtime(@path)
  def binread(*) = File.binread(@path)
  def write(data, *) = File.write(@path, data)
  def delete = File.delete(@path)
  alias_method :unlink, :delete
  def split = [dirname, basename]
  def each_child(with_dir = true, &block) = children(with_dir).each(&block)
  def read(*) = File.read(@path)
  def readlines(*) = File.readlines(@path)
  def expand_path(dir = nil) = Pathname.new(dir ? File.expand_path(@path, dir.to_s) : File.expand_path(@path))
  def realpath(dir = nil) = Pathname.new(dir ? File.realpath(@path, dir.to_s) : File.realpath(@path))
  def children(with_dir = true) = Dir.children(@path).map { |c| with_dir ? self + c : Pathname.new(c) }
  def entries = Dir.entries(@path).map { |c| Pathname.new(c) }
  def glob(pattern) = Dir.glob(File.join(@path, pattern.to_s)).map { |f| Pathname.new(f) }
  def self.glob(pattern) = Dir.glob(pattern).map { |f| Pathname.new(f) }
  def self.pwd = Pathname.new(Dir.pwd)

  def __basename(p) = p == "/" ? "/" : p.delete_suffix("/").split("/").last.to_s
end

module Kernel
  def Pathname(p) = Pathname.new(p)
end
