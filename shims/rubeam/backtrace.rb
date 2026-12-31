# caller_locations and caller for RuBEAM, read from the BEAM stack (see
# RuBEAM.Native.Thread.caller_locations): Rails::Engine finds an app's root
# by them. A method that ended in a tail call has no frame left to show.
class Thread
  module Backtrace
    class Location
      attr_reader :path, :lineno, :label

      def initialize(path, lineno, label)
        @path = path
        @lineno = lineno
        @label = label
      end

      def absolute_path = File.expand_path(@path)
      def base_label = @label.delete_prefix("block in ")
      def to_s = "#{@path}:#{@lineno}:in '#{@label}'"
      def inspect = to_s.inspect
    end
  end

  # the caller's caller first, as Ruby's (each frame read at once here)
  def self.each_caller_location(&block)
    __native__(:Thread, :caller_locations, 2, nil).each { |(path, line, label)| yield Backtrace::Location.new(path, line, label) }
    nil
  end
end

def caller_locations(start = 1, length = nil)
  start, length = start.begin, (start.size if start.end) if start.is_a?(Range)
  __native__(:Thread, :caller_locations, start, length).map { |(path, line, label)| Thread::Backtrace::Location.new(path, line, label) }
end

def caller(start = 1, length = nil)
  start, length = start.begin, (start.size if start.end) if start.is_a?(Range)
  __native__(:Thread, :caller_locations, start, length).map { |(path, line, label)| "#{path}:#{line}:in '#{label}'" }
end
