begin
  require "no_such_old_gem"
rescue LoadError
  warn "Images::Old requires the no_such_old_gem gem"
  raise
end
module Images
  class Old; end
end
