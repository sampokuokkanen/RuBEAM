# which of a job's arguments are keywords, in what is stored and when it runs
require "active_job"
require "logger"
ActiveJob::Base.logger = Logger.new(nil)
class J < ActiveJob::Base
  def perform(*) = nil
end
def a(j) = p(j.serialize["arguments"])
a J.new({a: 1})
a J.new(a: 1)
a J.new({a: 1}, b: 2)
a J.new({"x" => {y: 1}}, 2)
class K < ActiveJob::Base
  self.queue_adapter = :test
  def self.go(*args, **kw) = perform_later(*args, **kw)
end
K.go({a: 1})
K.perform_later({a: 1}, 3)
p K.queue_adapter.enqueued_jobs.map { |j| j["arguments"] }
class S < ActiveJob::Base
  self.queue_adapter = :inline
  def perform(a = nil, k: 0) = puts("S #{a.inspect} #{k.inspect}")
end
class H < ActiveJob::Base
  self.queue_adapter = :inline
  def perform(h) = p(h)
end
S.perform_later(k: 1)
S.perform_later({"k" => 1})
S.perform_later({k: 1}, k: 2)
S.perform_now({k: 5})
H.perform_later(k: 1)
H.perform_later({k: 1})
S.new(1, k: 2).tap { |j| d = j.serialize; again = S.deserialize(d); p again.serialize["arguments"]; again.perform_now; p again.serialize["arguments"] }
