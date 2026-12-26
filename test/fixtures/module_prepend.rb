# a module that prepends another, in its body and from outside
module Check
  def step!(n = 1) = @open ? "refused" : "checked " + super
  def only = "only"
end
module Loud
  def name = super.upcase
end
module Steps
  prepend Check
  def step!(n = 1) = "step #{n}"
  def name = "steps"
end
Steps.prepend Loud
class Job
  include Steps
  def initialize(open) = @open = open
end
class Named < Job
  def step!(n = 5) = "named " + super
end
p Job.new(false).step!, Job.new(false).step!(3), Job.new(true).step!, Job.new(true).only, Job.new(true).name
p Named.new(false).step!
