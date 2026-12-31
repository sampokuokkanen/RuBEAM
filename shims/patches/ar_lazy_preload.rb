# rubeam: the gem loads an association for every record a query gave when one of them is asked for it, by changing
# the others, which the program holds. Here it holds copies, which nothing else changes. So the hooks that every
# query and association would run are left out (without `auto_preload` and these methods they do nothing), and what
# asks for the preloading says what to use instead.
require "active_record"
require "active_record/base"
require "active_record/relation"
require "ar_lazy_preload/version"

module ArLazyPreload
  def self.unsupported!(what)
    raise NotImplementedError, "#{what} isn't supported on RuBEAM: ar_lazy_preload loads associations into records that the program " \
      "already holds, which are copies here. Name the associations in the query: `includes(:posts)` or `preload(:posts)`"
  end

  class Configuration
    def auto_preload = false
    def auto_preload? = false

    def auto_preload=(on)
      ArLazyPreload.unsupported!("ArLazyPreload.config.auto_preload = true") if on
    end
  end

  def self.config = @config ||= Configuration.new
end

class ActiveRecord::Relation
  def lazy_preload(*) = ArLazyPreload.unsupported!("lazy_preload")
  def preload_associations_lazily = ArLazyPreload.unsupported!("preload_associations_lazily")
end

class ActiveRecord::Base
  def self.lazy_preload(*) = ArLazyPreload.unsupported!("lazy_preload")
  def self.preload_associations_lazily = ArLazyPreload.unsupported!("preload_associations_lazily")

  def skip_preload = self
end
