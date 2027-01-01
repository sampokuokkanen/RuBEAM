require "uri"
r = URI::RFC2396_PARSER.regexp.fetch(:ABS_URI)
["https://a.com/b/c?d=1#e", "a/b", "http://x y", "mailto:a@b.c", "http://[::1]/", " http://a.b "].each { |u| p u.match?(r) }
p URI::RFC2396_PARSER.regexp[:ABS_URI].equal?(nil)
