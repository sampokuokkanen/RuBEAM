# RuBEAM: `extend FriendlyId` in a model is `extend FriendlyId::Base; include FriendlyId::Model` and a call of this
# (RuBEAM.FriendlyId). See friendly_id/configuration.rb.
module FriendlyId
  def self.extended(model_class)
    unless model_class.respond_to?(:friendly_id)
      raise NotImplementedError, "FriendlyId for #{model_class}: write `extend FriendlyId` in the class's body"
    end
    config = Configuration.new(model_class)
    FriendlyId.defaults.call config
    model_class.instance_variable_set(:@friendly_id_config, config)
  end
end
