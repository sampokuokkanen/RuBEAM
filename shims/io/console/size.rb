# `require "io/console/size"` for Corundum: io-console's fallback, which is
# all there is here (no terminal to ask). Action Dispatch's route inspector
# sizes its table by it.
class IO
  def self.default_console_size
    lines = ENV["LINES"].to_i
    columns = ENV["COLUMNS"].to_i
    [lines.positive? ? lines : 25, columns.positive? ? columns : 80]
  end

  def self.console_size = default_console_size
end
