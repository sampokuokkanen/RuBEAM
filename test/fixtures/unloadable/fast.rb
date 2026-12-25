begin
  require "no_such_image_gem"
rescue LoadError
  raise LoadError, "Images::Fast requires the no_such_image_gem gem"
end
module Images
  class Fast; end
end
