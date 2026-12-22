# frozen_string_literal: true

require_relative 'period'

# Corundum: a log file is held by a process of its own (Corundum.Native.LogFile),
# because the original's File is the opener's, and its rotation replaces @dev,
# which other copies of the logger (each request has one) wouldn't see. The
# file's writes, rotation and reopening happen there; when to rotate and the
# names are worked out here, as in the original. Two programs rotating one log
# at the same moment aren't kept apart: there's no flock on the BEAM.
class Logger
  # What LogDevice#dev is for a file.
  class LogFile # :nodoc:
    def initialize(path, header) = @file = __native__(:LogFile, :open, path, header)
    def limits(max_size, next_at) = __native__(:LogFile, :limits, @file, max_size, next_at)
    # nil, or the number to give to shift, before write_now
    def write_unless_due(message) = __native__(:LogFile, :write, @file, message)
    def write_now(message) = __native__(:LogFile, :write_now, @file, message)
    def shift(number, target, keep, header, next_at) = __native__(:LogFile, :shift, @file, number, target, keep, header, next_at)
    def open_again(path, header) = __native__(:LogFile, :reopen, @file, path, header)
    def path = __native__(:LogFile, :path, @file)
    def closed? = __native__(:LogFile, :closed?, @file)
    def close = __native__(:LogFile, :close, @file)

    def write(message)
      write_now(message)
      message.bytesize
    end
  end

  # Device used for logging messages.
  class LogDevice
    # (Period's methods are called on it: a class including a module with a bare
    # module_function doesn't get its methods in Corundum yet)

    attr_reader :dev
    attr_reader :filename
    include MonitorMixin

    def initialize(
      log = nil, shift_age: nil, shift_size: nil, shift_period_suffix: nil,
      binmode: false, reraise_write_errors: [], skip_header: false
    )
      @dev = @filename = @shift_age = @shift_size = @shift_period_suffix = nil
      @binmode = binmode
      @reraise_write_errors = reraise_write_errors
      @skip_header = skip_header
      mon_initialize
      set_dev(log)
      set_file(shift_age, shift_size, shift_period_suffix) if @filename
    end

    def write(message)
      handle_write_errors("writing") do
        if LogFile === @dev
          due = @dev.write_unless_due(message)
          if due
            handle_write_errors("shifting") { shift_log(due) }
            @dev.write_now(message)
          end
        else
          @dev.write(message)
        end
      end
    end

    def close
      @dev.close rescue nil
    end

    def reopen(log = nil, shift_age: nil, shift_size: nil, shift_period_suffix: nil, binmode: nil)
      # reopen the same filename if no argument, do nothing for IO
      log ||= @filename if @filename
      @binmode = binmode unless binmode.nil?
      if log
        if LogFile === @dev && !stream?(log)
          # (the same process, so that every copy of the logger follows)
          @dev.open_again(path_of(log), log_header)
          @filename = log
        else
          @dev.close rescue nil if @filename # close only file opened by Logger
          @filename = nil
          set_dev(log)
        end
        set_file(shift_age, shift_size, shift_period_suffix) if @filename
      end
      self
    end

  private

    # :stopdoc:

    def stream?(log) = log.respond_to?(:write) && log.respond_to?(:close) && !log.is_a?(Pathname)

    def path_of(log) = log.respond_to?(:to_path) ? log.to_path : log

    def set_dev(log)
      if stream?(log)
        @dev = log
        if log.respond_to?(:path) and path = log.path
          if File.exist?(path)
            @filename = path
          end
        end
      else
        @dev = LogFile.new(path_of(log), log_header)
        @filename = log
      end
    end

    def set_file(shift_age, shift_size, shift_period_suffix)
      @shift_age = shift_age || @shift_age || 7
      @shift_size = shift_size || @shift_size || 1048576
      @shift_period_suffix = shift_period_suffix || @shift_period_suffix || '%Y%m%d'

      by_size = @shift_age.is_a?(Integer)
      return if by_size && @shift_age <= 0 && !(LogFile === @dev)

      # a File given by the caller (Rails' default_log_file) that is to be rotated
      @dev = LogFile.new(path_of(@filename), log_header) unless LogFile === @dev
      if by_size
        @dev.limits(@shift_age > 0 ? @shift_size : nil, nil)
      else
        @dev.limits(nil, Period.next_rotate_time(Time.at(File.mtime(path_of(@filename))), @shift_age).to_f)
      end
    end

    def handle_write_errors(mesg)
      yield
    rescue *@reraise_write_errors
      raise
    rescue
      warn("log #{mesg} failed. #{$!}")
    end

    def log_header
      "# Logfile created on %s by %s\n" % [Time.now.to_s, Logger::ProgName] unless @skip_header
    end

    def shift_log(due)
      if @shift_age.is_a?(Integer)
        @dev.shift(due, nil, @shift_age, log_header, nil)
      else
        now = Time.now
        target = age_file(Period.previous_period_end(now, @shift_age))
        @dev.shift(due, target, 0, log_header, Period.next_rotate_time(now, @shift_age).to_f)
      end
    end

    def age_file(period_end)
      suffix = period_end.strftime(@shift_period_suffix)
      base = "#{path_of(@filename)}.#{suffix}"
      return base unless File.exist?(base)
      # try to avoid filename crash caused by Timestamp change.
      # .99 can be overridden; avoid too much file search with 'loop do'
      idx = 1
      idx += 1 while idx < 100 && File.exist?("#{base}.#{idx}")
      "#{base}.#{idx}"
    end
  end
end
