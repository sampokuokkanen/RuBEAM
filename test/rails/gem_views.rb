# Templates in the app/views of a gem on the load path: compiled with the program,
# as the app's own are, but one that declares its locals (compiled when it's first
# rendered) and one the compiler can't do, which is an error only if it's rendered.
require "action_controller"
require "gem_views_gem"

html = NoticesController.render(:index, assigns: { notices: ["one", "two <b>"] })
puts html
if defined?(RuBEAM::Views::METHODS)
  ahead = RuBEAM::Views::METHODS.keys.select { |path| path.include?("gem_views_gem") }.map { |path| File.basename(path) }.sort
  raise "compiled ahead: #{ahead}" unless ahead == %w[_notice.html.erb _optional.html.erb index.html.erb notices.html.erb show.html.erb]
end

# declared locals: what doesn't fit them, an error inside, and an app's own template
def show_error(name, locals)
  NoticesController.render(partial: "notices/#{name}", locals: locals)
rescue => e
  puts e.class, e.message.sub(__dir__, "").sub(/ for .*test\/rails/, " for ")
end

show_error "declared", { size: 1, other: 2 }
show_error "declared", { color: "blue" }
show_error "raising", { size: 4 }
NoticesController.append_view_path File.join(__dir__, "app/views")
puts NoticesController.render(partial: "gem_views/own", locals: { size: 5 })
puts NoticesController.render(partial: "notices/item", collection: %w[a b])
puts NoticesController.render(partial: "notices/item", collection: %w[c d], locals: { tag: "dt" })
