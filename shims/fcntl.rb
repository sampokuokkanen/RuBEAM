# The constants, with macOS's and Linux's common values: IO#fcntl isn't there.
module Fcntl
  F_DUPFD = 0
  F_GETFD = 1
  F_SETFD = 2
  F_GETFL = 3
  F_SETFL = 4
  FD_CLOEXEC = 1
end
