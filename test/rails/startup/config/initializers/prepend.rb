module Loud
  def to_s = super.upcase
end
Shout.prepend(Loud)

Rails.application.config.to_prepare do
  Page.prefix = "p"
end
