# `require "io/wait"`: IO has no readiness methods here (wait_readable and the
# like raise NoMethodError), as sockets aren't supported from Ruby.
