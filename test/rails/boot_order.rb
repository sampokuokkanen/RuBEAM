# Rails constants named in the main script, after a controller has loaded
# ActionView: their files load where CRuby's autoload would load them, not
# ahead of the files that need them first (ActionView::Base's :action_view
# hooks use LookupContext).
require "action_controller"

class PagesController < ActionController::Base
end

lc = ActionView::LookupContext.new([])
p lc.formats.first(3)
p lc.handlers.include?(:erb)
p ActionDispatch::ParamBuilder.new(32).class.name
p ActionView::Base.default_formats.include?(:json)
