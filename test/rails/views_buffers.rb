# where a template writes: its own buffer, and the one a block is given
# (capture, content_tag, with_output_buffer); and the check of a tag's name
require "action_controller"

module Rails
  class Railtie; end
end

module TagsHelper
  def outer_tag(id, &) = tag.div(id: id, data: { a: 1 }, &)
  def inner_tag(id, &) = tag.div(id: id, &)
end

class BuffersController < ActionController::Base
  helper TagsHelper
  self.view_paths = [File.join(__dir__, "app/views")]
end

puts BuffersController.render("buffers/page", assigns: { x: "<x>" }, layout: false)

# a block that writes only blanks gives its last text as its value
puts BuffersController.render("buffers/blank", layout: false).inspect
