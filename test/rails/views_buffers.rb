# where a template writes: its own buffer, and the one a block is given
# (capture, content_tag, with_output_buffer); and the check of a tag's name
require "action_controller"

module Rails
  class Railtie; end
end

class BuffersController < ActionController::Base
  self.view_paths = [File.join(__dir__, "app/views")]
end

puts BuffersController.render("buffers/page", assigns: { x: "<x>" }, layout: false)
