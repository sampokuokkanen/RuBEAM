class LoudFilter < ActionController::Base::Filter
  def apply = super.upcase
end
