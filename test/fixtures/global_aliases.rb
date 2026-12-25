# English.rb is a list of `alias $LONG $x`
require "English"
"key: value" =~ /: /
p $PREMATCH, $MATCH, $POSTMATCH, $LAST_MATCH_INFO.pre_match
alias $OUT $stdout
def shout(s) = $OUT.puts(s.upcase)
shout "hello"
