# RuBEAM: a SafeBuffer is the same object for every string but for its text, so
# html_safe copies one made here (RuBEAM.Native.View.safe): 397 -> 190 ns, of
# which SafeBuffer.new was 269. A string that's an object itself (a subclass, a
# SafeBuffer) goes Rails' way.
module ActiveSupport
  class SafeBuffer
    RUBEAM_EMPTY = new("")

    # (what the last match was is the process's here, so the block of a gsub sees it; Rails sets it through the
    # block's binding)
    protected def set_block_back_references(block, match_data) = nil
  end
end

class String
  def html_safe
    __native__(:View, :safe, self, ActiveSupport::SafeBuffer::RUBEAM_EMPTY) || ActiveSupport::SafeBuffer.new(self)
  end
end
