# Templates Rails compiles as they're first rendered (outside app/views, which
# Corundum compiles with the program), inline templates, and rendering twice in
# one process. Erubi's handler sets the buffer in its properties before a bare
# `super`, which must pass them as they are then.
require "action_controller"

class NotesController < ActionController::Base
  self.view_paths = [File.join(__dir__, "runtime_views")]
end

2.times do
  puts NotesController.render(:index, assigns: { title: "Notes <1>", notes: %w(a b) }, layout: false)
end
puts NotesController.render(inline: "<%= 1 + 2 %> <%= '<b>' %>")
puts NotesController.render(inline: "<% 2.times do |i| %>[<%= i %>]<% end %>")
