module Pane::Tabs::RowHelper
  def pane_row(*names) = safe_join(names.map { |n| tag.b(n) }, " ")
end
