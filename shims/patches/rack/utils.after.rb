# Corundum: the array of values read from the headers is a copy, so another
# cookie is added by writing the header again, not with `<<` on what was read.
module Rack
  module Utils
    module_function

    def set_cookie_header!(headers, key, value)
      header = headers[SET_COOKIE]
      cookie = set_cookie_header(key, value)
      headers[SET_COOKIE] = header ? [*header, cookie] : cookie
    end
  end
end
