# `require "fileutils"` for Corundum: loads, but has no file IO yet.
module FileUtils
  def self.copy_file(*args) = raise(NotImplementedError, "FileUtils isn't supported yet (no file IO in Corundum)")
  def self.mkdir_p(*args) = copy_file
  def self.rm_rf(*args) = copy_file
  def self.cp(*args) = copy_file
  def self.mv(*args) = copy_file
  def self.touch(*args) = copy_file
end
