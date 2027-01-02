# Rack, gems and native shims

Gems that run as they are, and the ones with C extensions that are replaced.

- [Rack and the HTTP server](#rack-and-the-http-server)
- [Native shims: gems with C extensions](#native-shims-gems-with-c-extensions)
- [Nokogiri](#nokogiri)
- [Images: ruby-vips](#images-ruby-vips)
- [bcrypt](#bcrypt)
- [redcarpet](#redcarpet)
- [Gems that only load](#gems-that-only-load)
- [Faraday](#faraday)
- [Two real gems: `text` and `diff-lcs`](#two-real-gems-text-and-diff-lcs)

## Rack and the HTTP server

Rack 3.2 runs from the installed gem: `Rack::Builder`, `URLMap`, `Request`, `Response`, `MockRequest`, `Utils` and
middleware such as `ContentLength` (`test/fixtures/rack_app.rb`). A few places in it change an object that others hold,
and are patched (`shims/patches/rack/`): `Response#write`, a cookie added to the response's headers, `Sendfile`, and
rack-session's session, which is a holder.

```
rubeam serve [config.ru] [-p 9292] [-o 0.0.0.0]
```

`serve` turns `config.ru` into a `Rack::Builder` block at compile time (no `eval`; the settings and `require`s above the first `use` or `run` stay before the block, in their order) and runs it on `RuBEAM::Server`
(`require "rubeam/server"`; also `Rackup::Handler::RuBEAM`). The server is [Bandit](https://github.com/mtrudel/bandit),
Phoenix's own, with the app as its Plug (`lib/rubeam/native/server.ex`). `mix.exs` takes it from a fork with three pull
requests that write what a WebSocket is given at once in one go.

- There is a BEAM process per connection and one per request, HTTP/1.1 and HTTP/2 without TLS.
- Each request runs the app on its own copy, so state an app object keeps in ivars **doesn't carry over between
  requests**. Constants and class-level state do.
- A request body can be 64 MB (then 413). Nothing is compressed unless the app does it (`Rack::Deflater`), as under
  Puma.
- A request may take 128 MB of heap (`RUBEAM_REQUEST_MAX_HEAP`, in words): one past that is killed where the VM's own
  limit (`max_heap_size`) is crossed, answered 500, and the server log names the limit. A request that grows
  without end (a recursion with no base case, a JSON body nested a million deep) would otherwise take the machine's
  memory, and the VM with it: what a request holds goes away when its process ends, so it's spent on the machine, and
  the other requests with it.
- A header may be a String, whose lines are sent as one header each, or an Array. A body is closed when `each` raises
  too.

How fast it is, and its settings, are in [performance.md](performance.md#the-server).

## Native shims: gems with C extensions

A Ruby C extension is written against libruby (mutable objects with identity, Ruby's GC, calls back into the VM), so it
can't be loaded on the BEAM. RuBEAM replaces the gem instead (`lib/rubeam/native.ex`):

- `shims/<gem>.rb` is the gem's public Ruby API written in RuBEAM. It is compiled into RuBEAM, and `require "<gem>"`
  picks it ahead of the load path.
- It calls Elixir with `__native__(:Mod, :function, args...)`, which reaches only the modules registered in
  `RuBEAM.Native`. Native functions take and return RuBEAM values plus opaque handles, and are built on OTP first, with
  a NIF only where nothing on the BEAM fits.

Pure-Ruby stdlib pieces whose CRuby versions are C or rely on identity are shims as well: `set`, `strscan`, `cgi/escape`
and [others](rails.md#activesupport-and-compile-time-lowering).

A gem file that leans on aliasing can be patched without editing the gem: `shims/patches/<gem>/<file>.rb` replaces the
file whose path ends in `lib/<gem>/<file>.rb`, and `<file>.after.rb` is appended to it (as a file of its own,
`<path> (rubeam patch)`, in errors and for its RBS comments). A patch that starts with `# gem: <name>` is only for that gem,
told by its gemspec or folder: slim-i18n has i18n's files, and runs as it is.

## Nokogiri

`require "nokogiri"` gives `Nokogiri::XML`/`HTML`/`HTML4`/`HTML5`, `Document`, `DocumentFragment`,
`Node`/`Element`/`Text`/`Comment`/`CDATA`/`DTD`, `NodeSet`, `Attr`, `Namespace` and `ParseOptions`, with no libxml2.
Scripts recorded from the real gem check it (`test/fixtures/nokogiri_*.rb`).

- XML is parsed with OTP's `xmerl`. Like Nokogiri's default RECOVER mode, a broken document is repaired and the error
  goes to `doc.errors`; `{ |config| config.strict }` raises `Nokogiri::XML::SyntaxError`.
- HTML goes through a tolerant parser (`native/html.ex`): void elements, implied end tags for `p`/`li`/`td`/`tr`/…, raw
  `script`/`style`, character references, an `html`/`head`/`body` wrapper. It is not the full HTML5 tree-construction
  algorithm, so badly misnested markup can come out shaped differently.
- `Nokogiri::HTML5` is parsed by lexbor, in C, through [lazy_html](https://github.com/dashbitco/lazy_html)'s NIF
  (`native/html5.ex`): the HTML standard's own algorithm, with Nokogiri's limits (400 levels, 400 attributes). Rails'
  sanitizers use it, as on CRuby. Of 7,500 random pieces of markup, 98% give Nokogiri's own output. The rest: lexbor
  follows the newer rules for what a `<select>` may hold; a CDATA section in an `<svg>` or a `<math>` is written as
  escaped text; an `<image>` straight inside a `<table>` is dropped. Markup given to an element that's read in its own
  way (`tr.inner_html = "<td>…"`, `table`, `select`, `textarea`, svg's and math's) raises, and so does `to_xml`.
- XPath 1.0 (`native/xpath.ex`) and CSS selectors (`native/css.ex`) run on RuBEAM's own node table: all axes but
  `namespace`, the core function library, `tag#id.class[attr^=v]`, combinators, and
  `:nth-child`/`:not`/`:first-child`/`:has`/…. An XPath number that is NaN or Infinity comes back as `nil`.
- Namespaces work as in libxml2: `xmlns` declarations put elements in a namespace; XPath names are (namespace, local
  name), with the root's prefixes (`xmlns:` for the default) or a given hash as bindings; CSS `dc|creator`; `namespace`,
  `namespaces`, `namespace_definitions`, `remove_namespaces!`.
- The `encoding` argument converts the input [as strings are](semantics.md#strings-are-utf-8), and an encoding declared
  in the document is ignored.
- Output follows libxml2's formatting: XML indentation, newlines around HTML4 block elements, the HTML4 DOCTYPE and
  `<meta charset>` that libxml2 adds to HTML documents. Nodes have no `0x…` address in `inspect`.

**Documents are shared and can be edited.** Ruby code edits nodes in place
(`doc.css("a").each { |a| a["rel"] = "nofollow" }`, and Loofah's scrubbers depend on it), so the native side keeps the
document, a `Node` is a handle (document + node id), and edits through any handle are seen through all of them. The
editing API is supported: `[]=`, `remove_attribute`, `name=`, `content=`, `inner_html=`, `children=`, `add_child`/`<<`,
`prepend_child`, `add_next_sibling`/`after`, `add_previous_sibling`/`before`, `replace`, `swap`, `wrap`,
`unlink`/`remove`, `add_class`/`remove_class`, `create_element`/`create_text_node`/…, `fragment`, `dup`, and the same on
`NodeSet`. Like libxml2, adjacent text nodes merge, and nodes from another document are imported.

**Loofah** 2.25.3 and `crass` 1.0.8, its CSS parser, run from the installed gems with three patches: crass's parser
(`input.collect { ... input.consume ... }` inlined), Loofah's `const_set` of a mutated Set, and its per-document node
decorators. Every built-in scrubber, custom `Loofah::Scrubber`s, `style` sanitizing, `text`/`to_text`, fragments and
documents give CRuby's output byte for byte (`test/fixtures/loofah_sanitize.rb`).

| 500-row HTML table | Nokogiri | RuBEAM |
|---|---|---|
| parse | 2.4 ms | 13.6 ms |
| `css("tr.r1 td.price")` + text | 1.5 ms | 5.0 ms |
| `css("#t a")` + `["href"]` | 1.3 ms | 1.2 ms |
| `xpath("//tr[@class='r2']/td/a")` | 0.3 ms | 4.7 ms |

## Images: ruby-vips

`shims/vips.rb` runs libvips' command-line tools (`vips`, `vipsheader`), which have to be installed:
`brew install vips`, or `libvips-tools` on Debian. The gem calls the library inside the process, so an image that
crashes libvips takes the server with it; here only the tool dies, and it's a `Vips::Error`. An image is its file and
the operations to do, done when it's written or measured: each is a process to start, and between two of them the image
is a temporary file.

It has what Active Storage and `image_processing` resize, crop, rotate, convert and measure with (`test/vips/images.rb`,
against the gem). `Vips.block_untrusted` and `Vips.block("VipsForeignLoad…", true)` refuse the formats they do in the
gem. Allowing one untrusted format alone raises, and so do the library's other operations, such as `composite` and
`conv` (`sharpen:`). As the shim is always there, an app without the gem has its images measured too.

## bcrypt

The gem's Ruby runs as it is, on [bcrypt_elixir](https://github.com/riverrun/bcrypt_elixir)'s NIF in place of its C
extension (`shims/bcrypt_ext.rb`). A password hashed under CRuby is checked here, and the other way round
(`test/fixtures/bcrypt_engine.rb`). Hashing runs on a dirty scheduler, so other requests don't wait for it.

## redcarpet

A port of 3.6.1, its C extension included (`lib/rubeam/native/markdown.ex`): the parser and the HTML renderers in Elixir,
which call the methods a renderer of one's own defines, in the C's order and with its arguments. All extensions and
options are there, and `HTML_TOC`, `Safe`, `SmartyPants`, `StripDown`, `ManPage` and `RedcarpetCompat`; the command line
program isn't. The output is the gem's byte for byte, on 46,500 random documents too. What differs:

- A renderer is a value. What its methods keep (`@headers << text`) is there for `postprocess`, and afterwards in
  `markdown.renderer`, but not in the variable the renderer was made in. In a `Markdown` that is rendered in a thread
  but kept outside it, such a change raises.
- Bytes over 127 are never letters, as in CRuby on Linux. On macOS, in a UTF-8 locale, the C takes some for letters, so
  an address with a Japanese or accented character next to it can end elsewhere.
- A renderer derived from `Base` with `double_emphasis` but not `emphasis` leaves `*a*` as it is, where the C crashes. So
  with the other methods an extension calls (`underline`, `highlight`, `quote`, `strikethrough`).

A 3 KB document takes 0.12 ms, and 0.017 with the gem (load average 3-5). Methods in Ruby hardly change that.

## Gems that only load

`async` can be required, so that an app that has it compiles, and raises when it's used (`Async { … }`, `Async::Queue`,
`Semaphore`, `Barrier`): it needs CRuby's fiber scheduler. A thread is cheap here: use `Thread.new`.

`bootsnap` does nothing: RuBEAM has a cache of its own. `did_you_mean` has its spell checkers, but adds nothing to errors'
messages.

## Faraday

`Env` and `Response` are holders, as the middleware all change the same ones. A connection is a value: one kept on a
class (`@client ||= Faraday.new(…)`) serves every request, each with a copy, so `builder.locked?` stays false after a
request in the copy that's kept. Tested with `faraday-retry` and `net_http`, on 2.16. Its `:test` adapter doesn't work
yet: its stubs are shared objects.

## Noticed

Notifiers run from the installed gem (2.9, `test/rails/railtie_noticed.rb`), stored or ephemeral. The gem makes a class
for each notifier's notifications with `Class.new`; here `class Notification` is written into the notifier's body as it's
compiled, with the methods of `notification_methods do … end` (`RuBEAM.Noticed`). So that call has to stand in the
notifier's body: elsewhere it raises.

## FriendlyId

`extend FriendlyId` and `friendly_id :title, use: [:slugged, :history]` run from the installed gem
(`test/rails/ar_friendly_id.rb`). The gem includes the modules that `use` names as the model loads. Here the compiler does,
from the source (`RuBEAM.FriendlyId`), so they are named in the model, as symbols or strings. A model's settings are one
object that all processes share. Slugs, their history, scopes, sequences, reserved words and a locale's own column give
what they do on CRuby. What differs:

- `use: :finders` raises: write `Post.friendly.find(params[:id])`.
- A module of one's own given to `use`, or one that only `FriendlyId.defaults` names, raises: include it in the model.
  `:reserved` may be named there.
- A setting of a module that isn't in use can be set, where the gem has no such method.

## Geocoder

`geocoded_by` and `reverse_geocoded_by` in a model of Active Record's give what they do on CRuby, with `near`,
`nearbys`, `within_bounding_box`, distances and bearings. The gem's methods are Active Record's from the start, not from
when a railtie's hook runs. MongoDB's ORMs aren't tried.

## Sentry

Patches (`shims/patches/sentry*`) prepend and include at compile time what `Sentry.init` would at run time, and make the
hub, scopes, spans, settings and transport holders. The main hub is published, so each thread and request clones it.
What Sentry's server says about sending less is shared by all processes. Compared with CRuby on sentry-ruby 7.3 with its
dummy transport: tags, users, scopes, breadcrumbs of Net::HTTP and Redis, an exception, a transaction with its spans.
With sentry-rails 7.3: the controllers' transactions and spans, the breadcrumbs of Active Support's events, an exception
in an action. Not there: the counts of discarded events of all processes together, and its buffers for logs and metrics, which would
be each process's own. Sending to a real server hasn't been tried.

## ar_lazy_preload

It loads associations into records the program already holds, which are copies here. So its hooks are left out (a program
that only has it in its Gemfile runs as before), and `lazy_preload`, `preload_associations_lazily` and
`config.auto_preload = true` raise, naming `includes`.

## ViewComponent

4.25 runs with a few patches: components in templates of their own or inline, slots, collections, variants, inheritance.
A component and its slots are holders, as a view is: the block given to `render` changes the one that's rendering.
What a component's digest depends on (for `cache` blocks) is found in the text of its files, as there's no Prism: a
component named in a comment counts too, which only makes the digest change more often. The files must be there at run
time for that, as in Rails.

## DeviceDetector

1.1 answers as on CRuby. Its 18,000 regexps are parsed once, at the first question (1.2 s, in a process of its own), and
read by every request where they are; a user agent seen before takes 0.2 ms (both with a quick compile, at a load
average of 7).

## Two real gems: `text` and `diff-lcs`

Both run from unmodified source, and the test suite checks their output against CRuby's:

- `text` 1.3.1 (`gemtest/run_text.rb`), string distances and phonetics. Its algorithms take 1.2 (`levenshtein`) to 3.8
  (`metaphone`) times as long as with YJIT (`gemtest/bench_text.rb`). The regexp-heavy ones are the slow ones, as
  [`:re.run` costs more a call](semantics.md#regexps) than CRuby's whole match; metaphone runs 25 `gsub!`s per word.
- `diff-lcs` 1.6.2 (`gemtest/run_lcs.rb`): `lcs`, `diff`, `sdiff`, `patch` and string LCS, at 2.0-2.2 times YJIT's time
  (`gemtest/bench_lcs.rb`). Its core is mutable callback objects passed by reference, which [inout
  inference](semantics.md#mutation-swift-style-value-semantics) handles.
