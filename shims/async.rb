# async runs on CRuby's fiber scheduler, which there's no counterpart of here: a program can load
# it (ruby_llm asks for it where tools run concurrently), and what it's asked to do raises. A
# Thread is a BEAM process, as light as a fiber there, so threads do what Async is used for.
module Async
  def self.__unsupported = raise(NotImplementedError, "async needs CRuby's fiber scheduler: use Thread.new, which is as light in RuBEAM (thousands can wait at once)")

  class Task
    def self.current? = nil
    def self.current = raise(RuntimeError, "No async task available!")
  end

  class Queue
    def initialize(*) = Async.__unsupported
  end

  class Semaphore
    def initialize(*, **) = Async.__unsupported
  end

  class Barrier
    def initialize(*, **) = Async.__unsupported
  end
end

module Kernel
  def Async(...) = Async.__unsupported
  def Sync(...) = Async.__unsupported
end
