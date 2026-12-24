# Corundum: nothing to loop over. Rails reads the sockets of all WebSockets in one
# thread (with nio4r, a C extension); here each has a process, which its messages
# come to (Corundum::Native::Cable).
module ActionCable
  module Server
    class StreamEventLoop
    end
  end
end
