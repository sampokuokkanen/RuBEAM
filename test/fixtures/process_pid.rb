# the operating system's: the same in every thread
pid = Process.pid
p pid.is_a?(Integer), pid == Process.pid, Thread.new { Process.pid }.value == pid
