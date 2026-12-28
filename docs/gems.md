# Rack, gems and native shims

Gems that run unmodified, and the ones with C extensions that are replaced.

- [Rack and the HTTP server](#rack-and-the-http-server)
- [Native shims: gems with C extensions](#native-shims-gems-with-c-extensions)
- [Nokogiri](#nokogiri)
- [Images: ruby-vips](#images-ruby-vips)
- [bcrypt](#bcrypt)
- [A real gem: `text` 1.3.1](#a-real-gem-text-131)
- [A real gem: `diff-lcs` 1.6.2](#a-real-gem-diff-lcs-162)

## Rack and the HTTP server

Rack 3.2 runs **unmodified** from the installed gem: `Rack::Builder` (`use`/`map`/`run`, via
`instance_eval`), `URLMap`, `Request` (`params`, `GET`/`POST`, nested query parsing, cookies),
`Response`, `MockRequest`, `Utils` and middleware such as `ContentLength`
(`test/fixtures/rack_app.rb`, output identical to CRuby). One file of Rack is patched
(`shims/patches/rack/response.after.rb`: `Response#write` appended through a bound `Method`).

```
rubeam serve [config.ru] [-p 9292] [-o 0.0.0.0]
```

`serve` turns `config.ru` into a `Rack::Builder` block at compile time (no `eval`) and runs it on
`RuBEAM::Server` (`require "rubeam/server"`; also `Rackup::Handler::RuBEAM`). The server is
[Bandit](https://github.com/mtrudel/bandit), Phoenix's own, with the app as its Plug (`lib/rubeam/native/server.ex`):
a BEAM process per connection and one per request, HTTP/1.1 and HTTP/2 without TLS. A request body can be
64 MB (then 413). Nothing is compressed unless the app does it (`Rack::Deflater`), as under Puma. Elixir makes the Rack env
and sends the app's headers. A header may be a String, whose lines are sent as one header each, or an Array. A body is closed when `each` raises too. Because values are immutable, connections share nothing and need no locks. Each request runs
the app on its own copy, so state an app object keeps in ivars **doesn't carry over between
requests**. Constants and class-level state do.

`wrk -t4 -c64` on an M1 Pro, against the same `config.ru` (Builder + `map` + `ContentLength` +
`Rack::Request#params`):

| | req/s | avg latency |
|---|---|---|
| RuBEAM (`rubeam serve`) | 61.5k | 1.2 ms |
| CRuby 4.0 YJIT + Falcon 0.57, 8 processes | 83.3k | 1.5 ms |
| RuBEAM, bare lambda app (no Rack) | 86.0k | 0.8 ms |

## Native shims: gems with C extensions

A Ruby C extension is written against libruby (mutable objects with identity, Ruby's GC, calls
back into the VM), so it can't be loaded on the BEAM. RuBEAM replaces the gem instead
(`lib/rubeam/native.ex`):

- `shims/<gem>.rb` is the gem's public Ruby API written in RuBEAM. It is compiled into
  RuBEAM, and `require "<gem>"` picks it ahead of the load path.
- It calls Elixir with `__native__(:Mod, :function, args...)`, which reaches only the modules
  registered in `RuBEAM.Native` (`RuBEAM.Native.<Mod>`). Native functions take and return
  RuBEAM values plus opaque handles, built on OTP first and a NIF only where nothing on the
  BEAM fits.

Pure-Ruby stdlib pieces whose CRuby versions are C or rely on identity are shims as well:
`set` (`Set`, Hash-backed, CRuby 4.0's `inspect`; mentioning `Set` loads it, as in Ruby 3.2+),
`strscan` (`StringScanner`, matching in place on a sub-binary), and `cgi/escape`.

A gem file that leans on aliasing can be patched without editing the gem:
`shims/patches/<gem>/<file>.rb` replaces the file whose path ends in `lib/<gem>/<file>.rb`, and
`<file>.after.rb` is appended to it (as a file of its own, `<path> (rubeam patch)`, in errors and
for its RBS comments). Besides the [ActiveSupport and tzinfo ones](rails.md#activesupport-and-compile-time-lowering), three are for Loofah's stack: crass's parser
(`input.collect { ... input.consume ... }` inlined), Loofah's
`const_set` of a mutated Set, and Loofah's per-document node decorators.

## Nokogiri

`require "nokogiri"` gives `Nokogiri::XML`/`HTML`/`HTML4`, `Document`, `DocumentFragment`,
`Node`/`Element`/`Text`/`Comment`/`CDATA`/`DTD`, `NodeSet`, `Attr`, `Namespace` and
`ParseOptions`, with no libxml2:

- XML is parsed with OTP's `xmerl`. Like Nokogiri's default RECOVER mode, a broken document is
  repaired and the error goes to `doc.errors`; `{ |config| config.strict }` raises
  `Nokogiri::XML::SyntaxError`.
- HTML goes through a tolerant parser (`native/html.ex`): void elements, implied end tags for
  `p`/`li`/`td`/`tr`/…, raw `script`/`style`, character references, an `html`/`head`/`body`
  wrapper. It is not the full HTML5 tree-construction algorithm, so badly misnested markup can
  come out shaped differently.
- `Nokogiri::HTML5` is parsed by lexbor, in C, through [lazy_html](https://github.com/dashbitco/lazy_html)'s NIF
  (`native/html5.ex`): the HTML standard's own algorithm, with Nokogiri's limits (400 levels, 400 attributes). Rails'
  sanitizers use it, as on CRuby. Of 7,500 random pieces of markup, 98% give Nokogiri's own output
  (`test/fixtures/nokogiri_html5.rb`, `test/rails/views_sanitize_html5.rb`). The rest: lexbor follows the newer rules
  for what a `<select>` may hold; a CDATA section in an `<svg>` or a `<math>` is written as escaped text; an `<image>`
  straight inside a `<table>` is dropped. Markup given to an element that's read in its own way (`tr.inner_html =
  "<td>…"`, `table`, `select`, `textarea`, svg's and math's) raises, and so does `to_xml`.
- XPath 1.0 (`native/xpath.ex`) and CSS selectors (`native/css.ex`) run on RuBEAM's own node
  table: all axes but `namespace`, the core function library, `tag#id.class[attr^=v]`,
  combinators, and `:nth-child`/`:not`/`:first-child`/….
- Namespaces work as in libxml2: `xmlns` declarations put elements in a namespace; XPath names
  are (namespace, local name), with the root's prefixes (`xmlns:` for the default) or a given
  hash as bindings; CSS `dc|creator`; `namespace`, `namespaces`, `namespace_definitions`,
  `remove_namespaces!`.
- Output follows libxml2's formatting: XML indentation, newlines around HTML4 block elements,
  the HTML4 DOCTYPE and `<meta charset>` that libxml2 adds to HTML documents.

**Documents are shared, editable resources.** Ruby code edits nodes in place
(`doc.css("a").each { |a| a["rel"] = "nofollow" }`, and Loofah's scrubbers depend on it), so
a document is the one thing in RuBEAM with identity: the native side keeps it, a `Node` is a
handle (document + node id), and edits through any handle are seen through all of them. The rest
of the program still has value semantics. The editing API is supported: `[]=`, `remove_attribute`, `name=`,
`content=`, `inner_html=`, `children=`, `add_child`/`<<`, `prepend_child`, `add_next_sibling`/
`after`, `add_previous_sibling`/`before`, `replace`, `swap`, `wrap`, `unlink`/`remove`,
`add_class`/`remove_class`, `create_element`/`create_text_node`/…, `fragment`, `dup`, and the
same on `NodeSet`. Like libxml2, adjacent text nodes merge, and nodes from another document are
imported.

Six scripts (`test/fixtures/nokogiri_*.rb`: parsing, 76 XPath expressions, encodings, editing,
namespaces) give output identical to the real gem (1.19.7, libxml2), recorded in the test suite.
An XPath number that is NaN or Infinity comes back as `nil` (Ruby code has both), and nodes have
no `0x…` address in `inspect`.

**Loofah runs unmodified.** `loofah` 2.25.3 with `crass` 1.0.8 (its CSS parser), straight
from the installed gems: every built-in scrubber (`:strip`, `:prune`, `:escape`, `:whitewash`,
`:nofollow`, `:noopener`, `:noreferrer`, `:unprintable`, `:targetblank`,
`:newline_block_elements`), custom `Loofah::Scrubber`s (block or subclass), `style` attribute
sanitizing through crass, `text`/`to_text`, fragments and documents. The output is
byte-identical to CRuby + Nokogiri (`test/fixtures/loofah_sanitize.rb`). Besides the three patches
above, this took `included`/`extend` hooks, additive class reopening, chained `<<`, and a
fix to the loop-accumulator optimization when a user class also defines `<<`. Compiling Loofah,
crass and the shim takes about 6 s. It took 100 s before class modules stopped each carrying a copy of the
program's class table and a stub per method name.

| 500-row HTML table | Nokogiri | rubeam |
|---|---|---|
| parse | 2.4 ms | 13.6 ms |
| `css("tr.r1 td.price")` + text | 1.5 ms | 5.0 ms |
| `css("#t a")` + `["href"]` | 1.3 ms | 1.2 ms |
| `xpath("//tr[@class='r2']/td/a")` | 0.3 ms | 4.7 ms |

## Images: ruby-vips

`shims/vips.rb` runs libvips' command-line tools (`vips`, `vipsheader`), which have to be installed: `brew install vips`,
or `libvips-tools` on Debian. The gem calls the library inside the process, so an image that crashes libvips takes the
server with it; here only the tool dies, and it's a `Vips::Error`. An image is its file and the operations to do, done
when it's written or measured: each is a process to start, and between two of them the image is a temporary file.

It has what Active Storage and `image_processing` resize, crop, rotate, convert and measure with (`test/vips/images.rb`, against
the gem). `Vips.block_untrusted` and `Vips.block("VipsForeignLoad…", true)` refuse the formats they do in the gem.
Allowing one untrusted format alone raises, and so do the library's other operations, such as `composite` and `conv`
(`sharpen:`). As the shim is always there, an app without the gem has its images measured too.

## bcrypt

The gem's Ruby runs as it is, on [bcrypt_elixir](https://github.com/riverrun/bcrypt_elixir)'s NIF in place of its C extension
(`shims/bcrypt_ext.rb`). A password hashed under CRuby is checked here, and the other way round (`test/fixtures/bcrypt_engine.rb`).
Hashing runs on a dirty scheduler, so other requests don't wait for it.

## A real gem: `text` 1.3.1

`./rubeam -I path/to/text/lib script.rb` with `require "text"`. **The whole gem runs unmodified**
and gives CRuby's output for every algorithm (`gemtest/run_text.rb`, checked in the test suite).
Times are in-program seconds from `gemtest/bench_text.rb`, median of 7:

| algorithm | YJIT | rubeam | |
|---|---|---|---|
| levenshtein | 0.009 | 0.011 | 1.2× |
| soundex | 0.041 | 0.064 | 1.6× |
| white_similarity | 0.013 | 0.028 | 2.2× |
| double_metaphone | 0.015 | 0.038 | 2.5× |
| porter_stemming | 0.009 | 0.024 | 2.8× |
| metaphone | 0.018 | 0.068 | 3.8× |

The regexp-heavy algorithms are slower mainly because `:re.run` costs ≈265 ns per call on the
BEAM, against ≈60 ns for Onigmo on short strings. Metaphone runs 25 `gsub!`s per word. Regexps
that are plain literals (`/th/`, `/^wr/`, `/mb$/`) skip PCRE and use `:binary.match`.

What the gem needed:
- iterator blocks compiled as loops; small arrays as tuples
- [regexps](semantics.md#regexps)
- reopening `module Text` across files; `module_function :name`
- `BUGGY = STANDARD.dup; BUGGY[0] = …` (constants can be built inside their module body)
- `@cache[k] ||= …` memoization (a [mutating method](semantics.md#mutation-swift-style-value-semantics))
- `String#chop`; `tr` with ranges and `^`

## A real gem: `diff-lcs` 1.6.2

`require "diff/lcs"`, gem source unmodified: `lcs`, `diff`, `sdiff`, `patch` and string LCS give
CRuby's output (`gemtest/run_lcs.rb`, in the test suite). The gem's core is mutable callback
objects passed by reference, which [inout inference](semantics.md#mutation-swift-style-value-semantics) handles.

| call (`gemtest/bench_lcs.rb`) | YJIT | rubeam | |
|---|---|---|---|
| `lcs` (400 elements) ×20 | 0.0166 | 0.034 | 2.1× |
| `diff` ×20 | 0.0205 | 0.040 | 2.0× |
| `patch` ×10 | 0.0104 | 0.023 | 2.2× |
| `sdiff` on strings ×20 | 0.0203 | 0.043 | 2.1× |

The first working version was 4.4–8× slower. The rest of the gap is mostly `replace_next_larger`'s
binary search: a persistent-vector read costs a few `elem` calls where YJIT reads a C array.

What it needed: mutation inference, mixins, `class << X`, aliases, `undef`, constants inherited
from superclasses, `Hash.new` with a default block, `h[k] << x`, enumerator chains
(`reject.with_index`), `loop do`, `flatten` through `to_ary`, and integer bit operators.
