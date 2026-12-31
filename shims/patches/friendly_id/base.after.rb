# RuBEAM: see friendly_id/configuration.rb.
module FriendlyId
  module Base
    def friendly_id(base = nil, options = {}, &block)
      # (a model below one that has the settings gets a copy of them, for what it says itself)
      config = @friendly_id_config ||= base_class.friendly_id_config.dup.tap { |copy| copy.model_class = self }
      yield config if block
      config.dependent = options[:dependent]
      config.use options[:use]
      config.send :set, options.except(:dependent, :use).merge(base ? { base: base } : {})
    end

    # (in two calls: the relation is of a class made for the module that's named)
    def friendly
      if friendly_id_config.uses?("history")
        all.extending(FriendlyId::History::FinderMethods)
      else
        all.extending(FriendlyId::FinderMethods)
      end
    end

    # (read in requests: nothing is kept on the class then)
    def friendly_id_config = @friendly_id_config || base_class.friendly_id_config
    def primary_key_type = columns_hash[primary_key].type
  end
end
