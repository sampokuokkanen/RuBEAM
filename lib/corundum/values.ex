defmodule Corundum.Obj do
  @moduledoc "Instance of a user class. Immutable: ivars are fixed once `initialize` returns."
  defstruct [:class, mod: nil, ivars: %{}]
end

defmodule Corundum.Proc do
  @moduledoc "A block or lambda. `env` is a snapshot: closures capture values, not variables."
  defstruct [:params, :body, :env, :break_tag, lambda: false]
end

defmodule Corundum.Klass do
  # includes: mixin modules (their methods are copied in; kept for is_a?/===)
  # extends: modules the class itself extends (`extend M`, `extend self`)
  # own: names of the instance methods the class body itself defines (not
  # copied from a module), for instance_methods(false)
  defstruct [:name, :superclass, mod: nil, methods: %{}, smethods: %{}, attrs: [], includes: [], extends: [], own: nil, privates: nil, params: %{}, sparams: %{}, module?: false]
end

defmodule Corundum.Method do
  defstruct [:name, :params, :body, :owner, private: false]
end

defmodule Corundum.Env do
  @moduledoc """
  Interpreter environment. Threaded through evaluation and never mutated:
  every `ev/2` returns `{value, new_env}`.
  """
  defstruct locals: %{},
            captured: MapSet.new(),
            self: nil,
            program: nil,
            block: nil,
            frame: nil,
            ctx: nil,
            init?: false,
            mut?: false,
            break_tag: nil,
            # the slot (see Interpreter.make_block) a block writes captured variables to
            box: nil,
            # slots the env goes to after each statement, for `ensure`
            ens: []
end

defmodule Corundum.RubyError do
  defexception [:value]

  @impl true
  def message(%{value: %Corundum.Obj{class: c, ivars: iv}}), do: "#{iv[:"@message"]} (#{c})"

  def raise!(class, msg) do
    if System.get_env("CORUNDUM_DEBUG") == "raise", do: trace(class, msg)
    raise(__MODULE__, value: %Corundum.Obj{class: class, ivars: name_of(class, msg, %{"@message": msg})})
  end

  # NameError#name: the constant or method the error is about, which rescuers
  # read (Rails' reflection tells a missing model from other errors by it).
  # Every raise of these states it in the message, in Ruby's words.
  defp name_of(c, msg, iv) when c in ["NameError", "NoMethodError"] and is_binary(msg) do
    case Regex.run(~r/\A(?:uninitialized constant (?:\S+::)?(\S+)|undefined (?:local variable or )?method '([^']+)')/, msg) do
      [_, k] -> Map.put(iv, :"@name", {:sym, k})
      [_, "", m] -> Map.put(iv, :"@name", {:sym, m})
      _ -> iv
    end
  end

  defp name_of(_c, _msg, iv), do: iv

  # CORUNDUM_DEBUG=raise: where each error started, also when it's rescued
  # and raised again elsewhere
  defp trace(class, msg) do
    {:current_stacktrace, [_, _, _ | st]} = Process.info(self(), :current_stacktrace)
    IO.puts(:stderr, "[raise] #{msg} (#{class})\n" <> Exception.format_stacktrace(Enum.take(st, 8)))
  end
end

defmodule Corundum.Values do
  @moduledoc """
  Value representation (all plain, immutable Elixir terms):

    Integer/Float -> number        String -> binary        nil/true/false -> atoms
    Symbol        -> {:sym, "s"}   (never atoms: the BEAM atom table isn't GC'd)
    Array         -> list          Hash   -> {:hash, [{k, v}, ...]} (insertion ordered)
                                          or {:mhash, %{k => v}, [k, ...]} (keys newest first),
                                          for a hash grown past @big by writes (see mh/1)
    Range         -> {:range, first, last, exclusive?}
    Class         -> {:class, "Name"}      Future -> {:future, pid}
    Object        -> %Corundum.Obj{}       Proc   -> %Corundum.Proc{} | {:symproc, name}
  """
  alias Corundum.{Obj, Proc, Klass}

  @hierarchy [
    {"BasicObject", nil},
    {"Object", "BasicObject"},
    {"Regexp", "Object"},
    {"MatchData", "Object"},
    {"Enumerator", "Object"},
    {"RegexpError", "StandardError"},
    {"Numeric", "Object"},
    {"Integer", "Numeric"},
    {"Float", "Numeric"},
    {"String", "Object"},
    {"Symbol", "Object"},
    {"Array", "Object"},
    {"Hash", "Object"},
    {"Range", "Object"},
    {"NilClass", "Object"},
    {"TrueClass", "Object"},
    {"FalseClass", "Object"},
    {"Proc", "Object"},
    {"Class", "Object"},
    {"Module", "Object"},
    {"Future", "Object"},
    {"Math", "Object"},
    {"Process", "Object"},
    {"Exception", "Object"},
    {"Enumerable", "Object"},
    {"Comparable", "Object"},
    {"Encoding", "Object"},
    {"IO", "Object"},
    {"Method", "Object"},
    {"File", "IO"},
    {"Dir", "Object"},
    {"StandardError", "Exception"},
    {"RuntimeError", "StandardError"},
    {"ArgumentError", "StandardError"},
    {"TypeError", "StandardError"},
    {"NameError", "StandardError"},
    {"NoMethodError", "NameError"},
    {"ZeroDivisionError", "StandardError"},
    {"KeyError", "StandardError"},
    {"IndexError", "StandardError"},
    {"LocalJumpError", "StandardError"},
    {"NotImplementedError", "StandardError"},
    {"RangeError", "StandardError"},
    {"FloatDomainError", "RangeError"},
    {"StopIteration", "IndexError"},
    {"ClosedQueueError", "StopIteration"},
    {"ThreadError", "StandardError"},
    {"FiberError", "StandardError"},
    {"NoMatchingPatternError", "StandardError"},
    {"NoMatchingPatternKeyError", "NoMatchingPatternError"},
    {"UncaughtThrowError", "ArgumentError"},
    {"ScriptError", "Exception"},
    {"LoadError", "ScriptError"},
    {"SyntaxError", "ScriptError"},
    {"SecurityError", "Exception"},
    {"SignalException", "Exception"},
    {"Interrupt", "SignalException"},
    {"SystemExit", "Exception"},
    {"IOError", "StandardError"},
    {"EOFError", "IOError"},
    {"SystemCallError", "StandardError"},
    {"Errno::ENOENT", "SystemCallError"},
    {"Errno::EACCES", "SystemCallError"},
    {"Errno::EEXIST", "SystemCallError"},
    {"Errno::EINVAL", "SystemCallError"},
    {"Errno::EPIPE", "SystemCallError"},
    {"Errno::ECONNRESET", "SystemCallError"},
    {"Errno::ECONNREFUSED", "SystemCallError"},
    {"Errno::ECONNABORTED", "SystemCallError"},
    {"Errno::EMFILE", "SystemCallError"},
    {"Errno::EISDIR", "SystemCallError"},
    {"Errno::ENOTDIR", "SystemCallError"},
    {"Errno::ETIMEDOUT", "SystemCallError"},
    {"Errno::EAGAIN", "SystemCallError"},
    {"Errno::EWOULDBLOCK", "SystemCallError"},
    {"Errno::EBADF", "SystemCallError"},
    {"Errno::ENOTEMPTY", "SystemCallError"},
    {"Errno::EADDRINUSE", "SystemCallError"},
    {"Errno::EPERM", "SystemCallError"},
    {"Errno::ENOSPC", "SystemCallError"},
    {"Errno::EINTR", "SystemCallError"},
    {"Errno::EHOSTUNREACH", "SystemCallError"},
    {"Errno::ENETUNREACH", "SystemCallError"},
    {"Errno::ENOTCONN", "SystemCallError"},
    {"Errno::ESPIPE", "SystemCallError"},
    {"FrozenError", "RuntimeError"},
    {"Math::DomainError", "ArgumentError"},
    {"EncodingError", "StandardError"},
    {"Encoding::UndefinedConversionError", "EncodingError"},
    {"Encoding::InvalidByteSequenceError", "EncodingError"},
    {"Encoding::ConverterNotFoundError", "EncodingError"},
    {"Encoding::CompatibilityError", "EncodingError"},
    {"ImmutableError", "FrozenError"}
  ]

  @core_includes %{"Array" => ["Enumerable"], "Hash" => ["Enumerable"], "Range" => ["Enumerable"], "Enumerator" => ["Enumerable"],
                   "String" => ["Comparable"], "Symbol" => ["Comparable"], "Numeric" => ["Comparable"]}

  def base_classes,
    do: Map.new(@hierarchy, fn {n, s} -> {n, %Klass{name: n, superclass: s, includes: Map.get(@core_includes, n, [])}} end)
  def builtin?(name), do: List.keymember?(@hierarchy, name, 0)

  @doc "Read-only globals: the standard streams and separators"
  def special_global("$stdout"), do: {:io, :stdio}
  def special_global("$stderr"), do: {:io, :standard_error}
  def special_global("$stdin"), do: {:io, :stdin}
  def special_global("$/"), do: "\n"
  def special_global(g) when g in ["$,", "$;"], do: nil


  def builtin_superclass(name) do
    case List.keyfind(@hierarchy, name, 0) do
      {_, sup} -> sup
      nil -> nil
    end
  end

  @doc "Is `name` a builtin exception class (user classes may subclass those)?"
  def builtin_exception?("Exception"), do: true
  def builtin_exception?(nil), do: false

  def builtin_exception?(name) do
    case List.keyfind(@hierarchy, name, 0) do
      {_, sup} -> builtin_exception?(sup)
      nil -> false
    end
  end

  # Corundum follows Ruby 4.0's language and core library
  @globals %{"RUBY_VERSION" => "4.0.0", "RUBY_ENGINE" => "corundum", "RUBY_ENGINE_VERSION" => "0.1.0",
             "RUBY_PLATFORM" => "beam", "RUBY_DESCRIPTION" => "corundum 0.1.0 (Ruby 4.0.0 compatible) [beam]", "RUBY_PATCHLEVEL" => 0, "RUBY_RELEASE_DATE" => "2025-12-25",
             "RUBY_COPYRIGHT" => "corundum - Ruby on the BEAM",
             # IEEE 754 doubles, as in CRuby (the BEAM has no Infinity/NaN floats)
             "Float::MAX" => 1.7976931348623157e308, "Float::MIN" => 2.2250738585072014e-308,
             "Float::EPSILON" => 2.220446049250313e-16, "Float::DIG" => 15, "Float::MANT_DIG" => 53,
             "Float::MAX_10_EXP" => 308, "Float::MIN_10_EXP" => -307, "Float::MAX_EXP" => 1024,
             "Float::MIN_EXP" => -1021, "Float::RADIX" => 2,
             "Float::INFINITY" => :infinity, "Float::NAN" => {:nan},
             # the standard streams; the only IO objects (files are File class methods)
             "STDOUT" => {:io, :stdio},
             "STDERR" => {:io, :standard_error},
             "STDIN" => {:io, :stdin},
             "Regexp::IGNORECASE" => 1, "Regexp::EXTENDED" => 2, "Regexp::MULTILINE" => 4,
             "Regexp::FIXEDENCODING" => 16, "Regexp::NOENCODING" => 32,
             "File::SEPARATOR" => "/", "File::Separator" => "/", "File::ALT_SEPARATOR" => nil, "File::PATH_SEPARATOR" => ":", "File::NULL" => "/dev/null",
             # File::Constants open and flock flags (the darwin values CRuby reports)
             "File::RDONLY" => 0, "File::WRONLY" => 1, "File::RDWR" => 2, "File::APPEND" => 8, "File::CREAT" => 512,
             "File::EXCL" => 2048, "File::TRUNC" => 1024, "File::NONBLOCK" => 4, "File::BINARY" => 0, "File::SHARE_DELETE" => 0,
             "File::SYNC" => 128, "File::NOCTTY" => 131_072, "File::LOCK_SH" => 1, "File::LOCK_EX" => 2, "File::LOCK_NB" => 4,
             "File::LOCK_UN" => 8, "IO::SEEK_SET" => 0, "IO::SEEK_CUR" => 1, "IO::SEEK_END" => 2,
             "File::SEEK_SET" => 0, "File::SEEK_CUR" => 1, "File::SEEK_END" => 2,
             # Process.clock_gettime clocks (realtime 0; monotonic and the CPU clocks read the monotonic clock)
             "Process::CLOCK_REALTIME" => 0, "Process::CLOCK_MONOTONIC" => 1, "Process::CLOCK_PROCESS_CPUTIME_ID" => 2,
             "Process::CLOCK_THREAD_CPUTIME_ID" => 3}
  def globals, do: @globals

  def class_of({:regex, _, _}), do: "Regexp"
  def class_of({:match, _, _, _}), do: "MatchData"
  @doc "The class Ruby code sees: an extended object's is a hidden subclass, `+C+M` (Compiler.Extends)"
  def shown_class("+" <> rest), do: rest |> :binary.split("+") |> hd()
  def shown_class(c), do: c

  def class_of({:io, dev}) when is_pid(dev), do: "File"
  def class_of({:io, _}), do: "IO"

  def class_of(v) when is_integer(v), do: "Integer"
  def class_of(v) when is_float(v), do: "Float"
  # Float::INFINITY and its negation: the BEAM has no infinite floats
  def class_of(v) when v in [:infinity, :neg_infinity], do: "Float"
  # Float::NAN: a tuple, since compiled `==` compares atoms by identity, and NaN isn't equal to itself
  def class_of({:nan}), do: "Float"
  def class_of(v) when is_binary(v), do: "String"
  def class_of(nil), do: "NilClass"
  def class_of(true), do: "TrueClass"
  def class_of(false), do: "FalseClass"
  def class_of(v) when is_list(v), do: "Array"
  def class_of({:sym, _}), do: "Symbol"
  def class_of({:encoding, _}), do: "Encoding"
  def class_of({:hash, _}), do: "Hash"
  def class_of({:dhash, _, _}), do: "Hash"
  def class_of({:mhash, _, _}), do: "Hash"
  def class_of({:enum, _, _}), do: "Enumerator"
  def class_of({:range, _, _, _}), do: "Range"
  def class_of({:class, _}), do: "Class"
  def class_of({:future, _}), do: "Future"
  def class_of(%Obj{class: c}), do: c
  def class_of(%Proc{}), do: "Proc"
  def class_of({:method, _, _}), do: "Method"
  def class_of({:unbound_method, _, _, _}), do: "UnboundMethod"
  def class_of({:symproc, _}), do: "Proc"
  def class_of({:compose, _, _}), do: "Proc"
  def class_of(f) when is_function(f), do: "Proc"

  # a native handle kept in a shim's ivar (a database connection)
  def class_of(v) when is_reference(v) or is_pid(v) or is_port(v), do: "Object"
  def class_of(v), do: Corundum.RubyError.raise!("TypeError", "internal value leaked into Ruby code: #{Kernel.inspect(v, limit: 5, printable_limit: 80)}")

  def truthy(v), do: v != nil and v != false

  def ancestors(nil, _program), do: []

  def ancestors(name, program) do
    case :erlang.map_get(:classes, program) |> Map.get(name) do
      nil -> [name]
      %Klass{superclass: s, includes: inc} -> [name | inc] ++ ancestors(s, program)
    end
  end

  def is_a?({:class, _}, c, _program) when c in ["Module", "Object", "Kernel", "BasicObject"], do: true
  def is_a?({:class, k}, "Class", program), do: not module?(k, program)
  # (`extend M`, on it or a superclass)
  def is_a?({:class, k}, c, program), do: extends?(k, c, program)

  def is_a?(v, cname, program) do
    c = class_of(v)
    c == cname or descends?(c, cname, program)
  end

  defp extends?(nil, _c, _program), do: false

  defp extends?(k, c, program) do
    case program.classes do
      %{^k => %Klass{extends: ext, superclass: sup}} -> c in ext or extends?(sup, c, program)
      _ -> false
    end
  end

  defp descends?(c, cname, %{main: _} = program),
    do: Corundum.MethodCache.static(program, {:is_a, c, cname}, fn -> cname in ancestors(c, program) end)

  defp descends?(c, cname, program), do: cname in ancestors(c, program)

  @doc "is the class value `{:class, name}` a module"
  def module?(name, _program) when name in ["Kernel", "Comparable", "Enumerable", "Math", "Process"], do: true
  def module?(name, program), do: match?(%{^name => %{module?: true}}, program.classes)

  def subclass?(c, ancestor, program), do: ancestor in ancestors(c, program)

  @value_bases ["Hash", "Array", "String"]

  @doc """
  The builtin value class a user class extends (`class Headers < Hash` → "Hash"),
  or nil. Instances hold that value in the hidden `__value__` ivar; methods the
  class doesn't define act on it.
  """
  def value_base(c, program) do
    Enum.find([c | ancestors(c, program)], &(&1 in @value_bases))
  end

  def empty_value("Hash"), do: {:hash, []}
  def empty_value("Array"), do: []
  def empty_value("String"), do: ""

  # --- ordered hash helpers ---
  def h_get(pairs, k) do
    case List.keyfind(pairs, k, 0) do
      {_, v} -> {:ok, v}
      nil -> :error
    end
  end

  def h_put(pairs, k, v) do
    if List.keymember?(pairs, k, 0),
      do: List.keyreplace(pairs, k, 0, {k, v}),
      else: pairs ++ [{k, v}]
  end

  def h_delete(pairs, k), do: List.keydelete(pairs, k, 0)

  # --- large hashes ---
  # A pair list costs a scan per read and a copy per write: a Rack env of 60
  # keys took ~300 ns a read and ~720 ns a write, an Erlang map 53 and 75. But
  # a map hashes the whole key on every insert (~120 ns for a 29-byte string)
  # and a scan stops at the first differing byte: making the 40-key env a map
  # cost ~5 us a request and its reads didn't win it back (most are of its
  # first keys). A hash that writes take past @big keys becomes {:mhash, map,
  # keys newest first}; the keys keep Ruby's insertion order. Only reads and writes by key
  # are done on it (Builtins, compiled fast paths); everything else takes it
  # as pairs (hn/1). Keys compare as eql?, Ruby's: 1 and 1.0 are two.
  @big 64
  def big, do: @big

  @doc "a large hash as {:hash, pairs}: the form every Hash method takes"
  def hn({:mhash, m, rev}), do: {:hash, mh_pairs(m, rev)}
  def hn(h), do: h

  def mh_pairs(m, rev), do: List.foldl(rev, [], fn k, acc -> [{k, :erlang.map_get(k, m)} | acc] end)

  @doc "pairs past @big as a large hash; others as they are"
  def mh({:hash, p} = h) do
    if length(p) > @big, do: mh_from(p), else: h
  end

  def mh(h), do: h

  def mh_from(p), do: List.foldl(p, {:mhash, %{}, []}, fn {k, v}, acc -> mh_put(acc, k, v) end)

  # (one hash of the key: a new one is told by the size)
  def mh_put({:mhash, m, rev}, k, v) do
    m2 = :maps.put(k, v, m)
    if map_size(m2) == map_size(m), do: {:mhash, m2, rev}, else: {:mhash, m2, [k | rev]}
  end

  @doc """
  pairs with pairs merged in, a later value winning, in Ruby's order: O(n + m)
  where a write per key (h_put: a scan and a copy each) is O(n * m). Both lists
  have each key once, as a hash's pairs do.
  """
  def h_merge(p, []), do: p
  def h_merge([], q), do: q
  def h_merge(p, [{k, v}]), do: h_put(p, k, v)

  def h_merge(p, q) do
    # (no key in both, as `env.merge!(env_config)`: p's pairs, then q's, which
    # are shared, not copied. A scan of p per key of q, ~3 ns a pair)
    if length(p) * length(q) <= 4096 and not Enum.any?(q, fn {k, _} -> List.keymember?(p, k, 0) end),
      do: p ++ q,
      else: h_merge_maps(p, q)
  end

  defp h_merge_maps(p, q) do
    qm = :maps.from_list(q)
    pm = :maps.from_list(p)
    kept = Enum.map(p, fn {k, _} = kv -> (case qm do %{^k => v} -> {k, v}; _ -> kv end) end)
    kept ++ Enum.reject(q, fn {k, _} -> is_map_key(pm, k) end)
  end

  @doc "a large hash with pairs merged in"
  def mh_merge(h, q), do: List.foldl(q, h, fn {k, v}, acc -> mh_put(acc, k, v) end)

  @doc "pairs in order with each key once, the last value winning (a hash literal's)"
  def h_dedup(pairs) when length(pairs) <= 8, do: Enum.reduce(pairs, [], fn {k, v}, acc -> h_put(acc, k, v) end)

  def h_dedup(pairs) do
    m = :maps.from_list(pairs)
    if map_size(m) == length(pairs), do: pairs, else: dedup_slow(pairs, m)
  end

  defp dedup_slow(pairs, m) do
    {out, _} =
      List.foldl(pairs, {[], %{}}, fn {k, _}, {out, seen} ->
        if is_map_key(seen, k), do: {out, seen}, else: {[{k, :erlang.map_get(k, m)} | out], Map.put(seen, k, true)}
      end)

    Enum.reverse(out)
  end

  def mh_delete({:mhash, m, rev} = h, k) do
    case m do
      %{^k => v} -> {{:ok, v}, {:mhash, Map.delete(m, k), :lists.delete(k, rev)}}
      _ -> {:error, h}
    end
  end
  def h_from_lists(lists), do: Enum.reduce(lists, [], fn [k, v], acc -> h_put(acc, k, v) end)

  def to_list(%Corundum.Obj{ivars: %{__value__: v}}), do: to_list(v)
  def to_list(v) when is_list(v), do: v
  def to_list(nil), do: []
  def to_list({:hash, pairs}), do: Enum.map(pairs, fn {k, v} -> [k, v] end)
  def to_list({:dhash, pairs, _}), do: Enum.map(pairs, fn {k, v} -> [k, v] end)
  def to_list({:mhash, _, _} = h), do: to_list(hn(h))
  def to_list({:enum, a, _}), do: a

  def to_list({:range, a, b, ex}) when is_integer(a) and is_integer(b) do
    last = if ex, do: b - 1, else: b
    if last < a, do: [], else: Enum.to_list(a..last//1)
  end

  def to_list({:range, a, b, ex}) when is_binary(a) and is_binary(b), do: Corundum.Str.upto(a, b, ex)

  def to_list({:range, _, nil, _}),
    do: Corundum.RubyError.raise!("NotImplementedError", "endless ranges can't be expanded")

  def to_list(v), do: [v]

  def num_to_s(n) when is_integer(n), do: Integer.to_string(n)
  # Ruby's Float#to_s: the shortest round-trip digits, in exponent form when the
  # decimal point is more than 15 places right or 4 left ("1.0e+16", "1.0e-05")
  def num_to_s(f) when is_float(f) do
    # (Erlang's shortest form is Ruby's where Ruby writes no exponent and it
    # wrote none either: 1.2345, 100.0, -0.5; the general way is 0.8 us)
    s = :erlang.float_to_binary(f, [:short])

    if abs(f) >= 1.0e-4 and abs(f) < 1.0e15 and :binary.match(s, "e") == :nomatch,
      do: s,
      else: num_to_s_digits(f)
  end

  defp num_to_s_digits(f) do
    {sign, digits, decpt} = float_digits(f)

    body =
      cond do
        decpt > 15 or decpt < -3 ->
          {d, rest} = String.split_at(digits, 1)
          e = decpt - 1
          d <> "." <> if(rest == "", do: "0", else: rest) <> "e" <> if(e < 0, do: "-", else: "+") <> String.pad_leading(Integer.to_string(abs(e)), 2, "0")

        decpt <= 0 ->
          "0." <> String.duplicate("0", -decpt) <> digits

        decpt >= byte_size(digits) ->
          digits <> String.duplicate("0", decpt - byte_size(digits)) <> ".0"

        true ->
          {i, fr} = String.split_at(digits, decpt)
          i <> "." <> fr
      end

    sign <> body
  end

  # shortest round-trip digits (no leading/trailing zeros) and the decimal point position
  defp float_digits(f) do
    sign = if f < 0 or (f == 0.0 and <<f::float>> == <<-0.0::float>>), do: "-", else: ""
    str = Float.to_string(abs(f))
    {mant, exp} = case String.split(str, "e") do
      [m, e] -> {m, String.to_integer(e)}
      [m] -> {m, 0}
    end
    [ip, fp] = String.split(mant, ".")
    all = ip <> fp
    trimmed = String.trim_leading(all, "0")
    lead = byte_size(all) - byte_size(trimmed)
    digits = String.trim_trailing(trimmed, "0")

    if digits == "",
      do: {sign, "0", 1},
      else: {sign, digits, byte_size(ip) + exp - lead}
  end

  def describe(nil), do: "nil"
  def describe(true), do: "true"
  def describe(false), do: "false"
  def describe({:class, c}), do: "class #{c}"
  def describe(%Obj{class: "Object", ivars: iv}) when map_size(iv) == 0, do: "main:Object"
  def describe(v), do: "an instance of #{shown_class(class_of(v))}"

  @doc "The values of `a, *b, c = v` with those for targets after the splat moved before its own."
  def mlhs_order(v, nlefts, nafter) do
    l = if is_list(v), do: v, else: [v]
    {heads, rest} = Enum.split(l, nlefts)
    {mid, last} = Enum.split(rest, max(length(rest) - nafter, 0))
    pad(heads, nlefts) ++ pad(last, nafter) ++ mid
  end

  defp pad(l, n), do: l ++ List.duplicate(nil, n - length(l))
end
