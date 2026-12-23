# `require "fileutils"` for Corundum: mkdir_p, rm_rf and mv (what Rails' log and
# tmp directories need); the others raise.
module FileUtils
  def self.mkdir_p(list, **_options)
    [list].flatten.each do |dir|
      dir = dir.to_s
      next if File.directory?(dir)
      mkdir_p(File.dirname(dir))
      begin
        Dir.mkdir(dir)
      rescue Errno::EEXIST
        raise unless File.directory?(dir)
      end
    end
  end

  # (a link is removed, never what it leads to)
  def self.rm_rf(list, **_options)
    [list].flatten.each do |path|
      path = path.to_s
      if File.directory?(path) && !File.symlink?(path)
        Dir.children(path).each { |name| rm_rf(File.join(path, name)) }
        Dir.rmdir(path)
      elsif File.exist?(path) || File.symlink?(path)
        File.delete(path)
      end
    end
  end

  def self.remove_entry(path, force = false)
    raise Errno::ENOENT, path.to_s unless force || File.exist?(path.to_s) || File.symlink?(path.to_s)
    rm_rf(path)
  end

  def self.mv(from, to, **_options) = File.rename(from.to_s, File.directory?(to.to_s) ? File.join(to.to_s, File.basename(from.to_s)) : to.to_s)

  def self.copy_file(*args) = raise(NotImplementedError, "FileUtils has only mkdir_p, rm_rf, remove_entry and mv in Corundum so far")
  def self.cp(*args) = copy_file
  def self.touch(*args) = copy_file
end
