# `require "tempfile"` for Corundum: loads, but Tempfile needs file IO, which
# Corundum doesn't have yet (multipart uploads, rewindable input).
class Tempfile
  def self.new(*args) = raise(NotImplementedError, "Tempfile isn't supported yet (no file IO in Corundum)")
  def self.create(*args) = new
  def self.open(*args) = new
end
