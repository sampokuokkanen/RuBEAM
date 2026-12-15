require "strscan"
s = StringScanner.new("3.14 + foo(bar) ; héllo\nnext")
p s.scan(/\d+/), s.pos, s.scan(/\./), s.scan(/\d+/), s.matched, s.pre_match, s.post_match[0, 5]
p s.scan(/x/), s.matched?, s.skip(/\s+/), s.check(/\+/), s.pos, s.getch, s.scan_until(/\(/), s.pre_match
p s.scan(/(\w+)\)/), s[1], s[0], s.captures, s.size, s.matched_size
p s.exist?(/;/), s.skip_until(/;\s*/), s.peek(3), s.getch, s.charpos, s.pos, s.match?(/\w+/), s.bol?
s.scan(/llo\n/)
p s.bol?, s.rest, s.rest_size, s.eos?, s.scan(/\Anext/), s.eos?, s.inspect
s.unscan rescue p "unscan-error"
p s.pos, s.scan("ne"), s.scan("zz"), s.get_byte
s.reset
p s.pos, s.scan(/^3/), (s.pos = 5), s.scan(/\+/), s.rest[0, 4]
t = StringScanner.new("a,b")
p t.scan(/(\w)/), t[-1]
