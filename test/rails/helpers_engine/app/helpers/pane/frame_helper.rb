module Pane::FrameHelper
  def pane_frame(id, &block) = tag.section(id: "pane_#{id}", &block)
end
