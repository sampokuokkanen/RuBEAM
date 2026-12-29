# RuBEAM: `Sidekiq.transactional_push!` adds "client_class" to a constant, the names left out
# of what's stored in Redis, and to the Hash that a method returns. Both are values here, so
# the client leaves it out itself (also when only one job's class has the option, where
# Sidekiq stores it, unused).
module Sidekiq
  class Client
    def normalize_item(item) = super.except("client_class")
  end

  def self.transactional_push!
    self.default_job_options = {"client_class" => Sidekiq::TransactionAwareClient}
    true
  end
end
