# `require "tempfile"` for Corundum: a File in the temporary directory. In Ruby
# the garbage collector deletes one that's forgotten; here it stays until
# `close!`, `unlink` or the end of the block of `Tempfile.create`.
require "tmpdir"
require "corundum/holder"

class Tempfile
  include Corundum::Holder

  def self.open(*args, **options)
    file = new(*args, **options)
    return file unless block_given?

    begin
      yield file
    ensure
      file.close
    end
  end

  def self.create(basename = "", tmpdir = nil, mode: File::RDWR | File::CREAT | File::EXCL, anonymous: false, **options)
    raise NotImplementedError, "Tempfile.create(anonymous: true) isn't supported: leave it out" if anonymous

    path = Dir.__tmpname(basename, tmpdir)
    file = File.open(path, mode)
    return file unless block_given?

    begin
      yield file
    ensure
      file.close unless file.closed?
      File.unlink(path) if File.exist?(path)
    end
  end

  def initialize(basename = "", tmpdir = nil, mode: File::RDWR | File::CREAT | File::EXCL, binmode: false, **options)
    @path = Dir.__tmpname(basename, tmpdir)
    @file = File.open(@path, mode)
  end

  def path = @path
  def to_path = @path
  def write(*strings) = @file.write(*strings)
  def print(*strings) = @file.print(*strings)
  def puts(*lines) = @file.puts(*lines)

  def read(length = nil, buffer = nil)
    out = length ? @file.read(length) : @file.read
    buffer.replace(out || "") if buffer
    out
  end

  def gets = @file.gets
  def each_line(&block) = @file.each_line(&block)
  def rewind = @file.rewind
  def pos = @file.pos
  def seek(offset, whence = IO::SEEK_SET) = @file.seek(offset, whence)
  def eof? = @file.eof?
  def flush = (@file.flush; self)
  def closed? = @file.closed?
  def binmode = self

  def <<(string)
    @file.write(string)
    self
  end

  def size = @path && File.exist?(@path) ? File.size(@path) : 0
  def length = size

  # reads and writes from the start again, after a close
  def open
    @file.close unless @file.closed?
    @file = File.open(@path, "r+")
    self
  end

  def close(unlink_now = false)
    @file.close unless @file.closed?
    unlink if unlink_now
    nil
  end

  def close! = close(true)

  def unlink
    File.unlink(@path) if @path && File.exist?(@path)
    @path = nil
  end

  def delete = unlink

  def inspect = "#<Tempfile:#{@path}#{" (closed)" if closed?}>"
end
