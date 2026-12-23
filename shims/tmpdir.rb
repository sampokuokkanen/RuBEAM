# `require "tmpdir"` for Corundum (Dir.tmpdir is the runtime's)
require "fileutils"
require "securerandom"

class Dir
  # a new name in the directory: `base`, or ["base", ".ext"]
  def self.__tmpname(basename, tmpdir = nil)
    prefix, suffix = basename.is_a?(Array) ? basename : [basename, ""]
    prefix = prefix.to_s.delete("/")
    suffix = suffix.to_s.delete("/")
    File.join((tmpdir || Dir.tmpdir).to_s, "#{prefix}#{Time.now.strftime("%Y%m%d")}-#{Process.pid}-#{SecureRandom.alphanumeric(8).downcase}#{suffix}")
  end

  def self.mktmpdir(prefix_suffix = nil, tmpdir = nil, **options)
    path = Dir.__tmpname(prefix_suffix || "d", tmpdir)
    Dir.mkdir(path, 0700)
    return path unless block_given?

    begin
      yield path
    ensure
      FileUtils.remove_entry(path) if File.directory?(path)
    end
  end
end
