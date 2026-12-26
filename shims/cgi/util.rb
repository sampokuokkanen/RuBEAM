# Ruby 4.0's cgi/util warns that it's gone and loads cgi/escape. (Its warning asks
# for $VERBOSE, and RuBEAM has no global variables.)
require "cgi/escape"
