require "cgi/escape"
puts CGI.escapeHTML(%q{<a href="x">Tom & 'Jerry'</a>})
puts CGI.unescapeHTML("&lt;b&gt; &amp;amp; &#39; &#x41; &#66; &quot;")
puts CGI.escape("a b&c=d/é"), CGI.unescape("a+b%26c%3Dd%2F%C3%A9")
