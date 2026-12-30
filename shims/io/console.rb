# `require "io/console"` for RuBEAM: the terminal's size, as told by the environment.
# Reading keys without waiting for a line isn't supported.
require "io/console/size"

class IO
  def self.console(*) = nil
  def winsize = IO.console_size

  %i[raw noecho getch getpass cooked console_mode].each do |name|
    define_method(name) { |*| raise NotImplementedError, "IO##{name} isn't supported under RuBEAM: read a whole line with gets" }
  end
end
