# Templates in the app/views of a gem on the load path: compiled with the program,
# as the app's own are, but one that declares its locals (compiled when it's first
# rendered) and one the compiler can't do, which is an error only if it's rendered.
require "action_controller"
require "gem_views_gem"

html = NoticesController.render(:index, assigns: { notices: ["one", "two <b>"] })
puts html
if defined?(RuBEAM::Views::METHODS)
  ahead = RuBEAM::Views::METHODS.keys.map { |path| File.basename(path) }.sort
  raise "compiled ahead: #{ahead}" unless ahead == %w[_notice.html.erb _optional.html.erb index.html.erb notices.html.erb show.html.erb]
end
