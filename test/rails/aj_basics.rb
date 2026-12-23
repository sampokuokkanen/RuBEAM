# ActiveJob: enqueueing and performing, callbacks, retries, arguments
# (GlobalID included), with the inline and the test adapter
require "active_job"
ActiveJob::Base.logger = nil
ActiveJob::Base.queue_adapter = :inline
GlobalID.app = "corundum"

class Person
  include GlobalID::Identification
  attr_reader :id
  def initialize(id) = @id = id
  def self.find(id) = new(Integer(id))
  def self.primary_key = :id
  def self.where(conditions) = Array(conditions[:id]).map { |id| find(id) }
  def ==(other) = other.is_a?(Person) && id == other.id
end

class AddJob < ActiveJob::Base
  queue_as :low
  before_perform { |job| puts "before #{job.arguments.inspect}" }
  after_perform { puts "after" }
  def perform(a, b, times: 1) = puts("sum #{(a + b) * times}")
end

class GreetJob < ActiveJob::Base
  def perform(person, at) = puts("hello #{person.id} #{person.class} #{at.class} #{at}")
end

class FlakyJob < ActiveJob::Base
  discard_on(ArgumentError) { |job, error| puts "discarded: #{error.message} #{job.arguments} #{job.instance_variable_get(:@tried)}" }
  rescue_from(KeyError) { |error| puts "rescued: #{error.message}" }
  before_perform { @tried = true }
  after_discard { |job, error| puts "discard of #{job.class}, #{error.class}, #{job.executions}" }
  def perform(kind)
    raise ArgumentError, "bad" if kind == :bad
    raise KeyError, "key" if kind == :key
    puts "fine"
  end
end

AddJob.perform_later(1, 2)
AddJob.perform_later(1, 2, times: 3)
AddJob.perform_now(3, 4)
GreetJob.perform_later(Person.new(7), Date.new(2026, 12, 23))
%i[bad key ok].each { |k| FlakyJob.perform_later(k) }
job = AddJob.new(1, :x, "k" => [1.5])
p job.queue_name, job.serialize["arguments"], job.serialize["job_class"]
person, *rest = ActiveJob::Arguments.deserialize(ActiveJob::Arguments.serialize([Person.new(3), { a: [1, nil] }, 2.5]))
p person == Person.new(3), rest
begin
  ActiveJob::Arguments.serialize([Object.new])
rescue ActiveJob::SerializationError => e
  p e.class
end

ActiveJob::Base.queue_adapter = :test
AddJob.set(queue: :high, priority: 5).perform_later(5, 6)
q = ActiveJob::Base.queue_adapter.enqueued_jobs
p q.size, q.first["queue_name"], q.first["priority"], q.first["arguments"]

gid = Person.new(9).to_global_id
p gid.to_s, GlobalID::Locator.locate(gid.to_s).id, URI.parse(gid.to_s).class
