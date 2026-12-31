# the key of a cached fragment changes with every partial its template renders: Rails' digests of the templates
require "action_controller"
require "action_view"
ActionView::Base.logger = nil

%w[a b].each do |d|
  finder = ActionView::LookupContext.new([File.join(__dir__, "digest_views", d)])
  %w[posts/index posts/_post posts/show shared/_box shared/_tree shared/_named shared/_pair shared/_pong].each do |name|
    next unless finder.exists?(name.sub("/_", "/"), [], name.include?("/_"))

    puts "#{d} #{name} #{ActionView::Digestor.digest(name: name, format: :html, finder: finder)}"
  end
  p ActionView::Digestor.tree("posts/index", finder).to_dep_map
  ActionView::LookupContext::DetailsKey.clear
end
