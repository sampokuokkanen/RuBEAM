# RuBEAM: Sidekiq (this is its file) includes its options in ActiveJob::Base from a load
# hook, unless they're there. A class' modules are known when compiling, so they are.
class ActiveJob::Base
  include Sidekiq::Job::Options
end
