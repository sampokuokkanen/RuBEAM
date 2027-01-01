# The system's errors: each has its text before the message it's given
[Errno::EALREADY, Errno::EAFNOSUPPORT, Errno::EDESTADDRREQ, Errno::EMSGSIZE, Errno::ENETRESET, Errno::ENOPROTOOPT, Errno::ENOTSOCK, Errno::EPFNOSUPPORT, Errno::EPROTONOSUPPORT, Errno::EPROTOTYPE, Errno::ESHUTDOWN, Errno::ESOCKTNOSUPPORT, Errno::EBUSY, Errno::ECANCELED, Errno::EDEADLK, Errno::EDOM, Errno::ERANGE, Errno::EFAULT, Errno::EFBIG, Errno::ENOLCK, Errno::ENXIO, Errno::ENOTTY, Errno::EMLINK, Errno::ETXTBSY, Errno::ENODEV, Errno::EBADMSG].each do |k|
  begin
    raise k, "x"
  rescue SystemCallError => e
    p [e.class, e.message, k.new.message]
  end
end
