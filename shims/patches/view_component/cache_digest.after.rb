# RuBEAM: install! prepends these as the program starts, when classes are compiled already: prepended here
ActionView::DependencyTracker.singleton_class.prepend(ViewComponent::CacheDigest::DependencyTracking)
ActionView::Digestor.singleton_class.prepend(ViewComponent::CacheDigest::DigestorLookup)

module ViewComponent
  module CacheDigest
    def self.install! = nil
  end
end
