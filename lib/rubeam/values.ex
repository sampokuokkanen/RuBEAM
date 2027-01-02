defmodule RuBEAM.Obj do
  @moduledoc "Instance of a user class. Immutable: ivars are fixed once `initialize` returns."
  defstruct [:class, mod: nil, ivars: %{}]
end

defmodule RuBEAM.Proc do
  @moduledoc "A block or lambda. `env` is a snapshot: closures capture values, not variables."
  defstruct [:params, :body, :env, :break_tag, lambda: false]
end

defmodule RuBEAM.Klass do
  # params, sparams: each method's parameter list, by name; compiled classes
  # keep them compressed (Values.zterm, read with Values.unz)
  # includes: mixin modules (their methods are copied in; kept for is_a?/===)
  # extends: modules the class itself extends (`extend M`, `extend self`)
  # own: names of the instance methods the class body itself defines (not
  # copied from a module), for instance_methods(false)
  defstruct [:name, :superclass, mod: nil, methods: %{}, smethods: %{}, attrs: [], includes: [], extends: [], own: nil, privates: nil, sprivates: nil, params: %{}, sparams: %{}, module?: false]
end

defmodule RuBEAM.Method do
  defstruct [:name, :params, :body, :owner, private: false]
end

defmodule RuBEAM.Env do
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

defmodule RuBEAM.RubyError do
  defexception [:value]

  @impl true
  def message(%{value: %RuBEAM.Obj{class: c, ivars: iv}}), do: "#{RuBEAM.Values.exc_message(%RuBEAM.Obj{class: c, ivars: iv})} (#{c})"

  def raise!(class, msg) do
    if System.get_env("RUBEAM_DEBUG") == "raise", do: trace(class, msg)
    raise(__MODULE__, value: %RuBEAM.Obj{class: class, ivars: name_of(class, msg, %{__message: msg})})
  end

  # NameError#name: the constant or method the error is about, which rescuers
  # read (Rails' reflection tells a missing model from other errors by it).
  # Every raise of these states it in the message, in Ruby's words.
  defp name_of(c, msg, iv) when c in ["NameError", "NoMethodError"] and is_binary(msg) do
    case Regex.run(~r/\A(?:uninitialized constant (?:\S+::)?(\S+)|undefined (?:local variable or )?method '([^']+)')/, msg) do
      [_, k] -> Map.put(iv, :__name, {:sym, k})
      [_, "", m] -> Map.put(iv, :__name, {:sym, m})
      _ -> iv
    end
  end

  defp name_of(_c, _msg, iv), do: iv

  @doc "a KeyError, with the key that wasn't found and what it was asked of"
  def key_error!(msg, key, receiver),
    do: raise(__MODULE__, value: %RuBEAM.Obj{class: "KeyError", ivars: %{__message: msg, __key: key, __receiver: receiver}})

  # RUBEAM_DEBUG=raise: where each error started, also when it's rescued
  # and raised again elsewhere
  defp trace(class, msg) do
    {:current_stacktrace, [_, _, _ | st]} = Process.info(self(), :current_stacktrace)
    IO.puts(:stderr, "[raise] #{msg} (#{class})\n" <> Exception.format_stacktrace(Enum.take(st, 8)))
  end
end

defmodule RuBEAM.Values do
  @moduledoc """
  Value representation (all plain, immutable Elixir terms):

    Integer/Float -> number        String -> binary        nil/true/false -> atoms
    Symbol        -> {:sym, "s"}   (never atoms: the BEAM atom table isn't GC'd)
    Array         -> list          Hash   -> {:hash, [{k, v}, ...]} (insertion ordered)
                                          or {:mhash, %{k => v}, [k, ...]} (keys newest first),
                                          for a hash of more than @big keys (see mh/1)
    Range         -> {:range, first, last, exclusive?}
    Class         -> {:class, "Name"}      Future -> {:future, pid}
    Object        -> %RuBEAM.Obj{}       Proc   -> %RuBEAM.Proc{} | {:symproc, name}
  """
  alias RuBEAM.{Obj, Proc, Klass}

  @hierarchy [
    {"BasicObject", nil},
    {"Object", "BasicObject"},
    {"Regexp", "Object"},
    {"MatchData", "Object"},
    {"Struct", "Object"},
    {"Data", "Object"},
    {"Enumerator", "Object"},
    {"RegexpError", "StandardError"},
    {"Regexp::TimeoutError", "RegexpError"},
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
    {"Process::Status", "Object"},
    {"File", "IO"},
    {"Dir", "Object"},
    {"StandardError", "Exception"},
    {"SystemStackError", "Exception"},
    {"NoMemoryError", "Exception"},
    {"RuntimeError", "StandardError"},
    {"ArgumentError", "StandardError"},
    {"TypeError", "StandardError"},
    {"NameError", "StandardError"},
    {"NoMethodError", "NameError"},
    {"ZeroDivisionError", "StandardError"},
    {"KeyError", "IndexError"},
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
    {"AbstractMethodError", "ScriptError"},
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
    {"Errno::EADDRNOTAVAIL", "SystemCallError"},
    {"Errno::ECHILD", "SystemCallError"},
    {"Errno::EHOSTDOWN", "SystemCallError"},
    {"Errno::EINPROGRESS", "SystemCallError"},
    {"Errno::EIO", "SystemCallError"},
    {"Errno::EISCONN", "SystemCallError"},
    {"Errno::ELOOP", "SystemCallError"},
    {"Errno::ENAMETOOLONG", "SystemCallError"},
    {"Errno::ENETDOWN", "SystemCallError"},
    {"Errno::ENFILE", "SystemCallError"},
    {"Errno::ENOBUFS", "SystemCallError"},
    {"Errno::ENOEXEC", "SystemCallError"},
    {"Errno::ENOMEM", "SystemCallError"},
    {"Errno::ENOSYS", "SystemCallError"},
    {"Errno::ENOTSUP", "SystemCallError"},
    {"Errno::EOPNOTSUPP", "SystemCallError"},
    {"Errno::EPROTO", "SystemCallError"},
    {"Errno::EALREADY", "SystemCallError"},
    {"Errno::EAFNOSUPPORT", "SystemCallError"},
    {"Errno::EDESTADDRREQ", "SystemCallError"},
    {"Errno::EMSGSIZE", "SystemCallError"},
    {"Errno::ENETRESET", "SystemCallError"},
    {"Errno::ENOPROTOOPT", "SystemCallError"},
    {"Errno::ENOTSOCK", "SystemCallError"},
    {"Errno::EPFNOSUPPORT", "SystemCallError"},
    {"Errno::EPROTONOSUPPORT", "SystemCallError"},
    {"Errno::EPROTOTYPE", "SystemCallError"},
    {"Errno::ESHUTDOWN", "SystemCallError"},
    {"Errno::ESOCKTNOSUPPORT", "SystemCallError"},
    {"Errno::EBUSY", "SystemCallError"},
    {"Errno::ECANCELED", "SystemCallError"},
    {"Errno::EDEADLK", "SystemCallError"},
    {"Errno::EDOM", "SystemCallError"},
    {"Errno::ERANGE", "SystemCallError"},
    {"Errno::EFAULT", "SystemCallError"},
    {"Errno::EFBIG", "SystemCallError"},
    {"Errno::ENOLCK", "SystemCallError"},
    {"Errno::ENXIO", "SystemCallError"},
    {"Errno::ENOTTY", "SystemCallError"},
    {"Errno::EMLINK", "SystemCallError"},
    {"Errno::ETXTBSY", "SystemCallError"},
    {"Errno::ENODEV", "SystemCallError"},
    {"Errno::EBADMSG", "SystemCallError"},
    {"Errno::EROFS", "SystemCallError"},
    {"Errno::ESRCH", "SystemCallError"},
    {"Errno::EXDEV", "SystemCallError"},
    {"FrozenError", "RuntimeError"},
    {"Math::DomainError", "StandardError"},
    {"EncodingError", "StandardError"},
    {"Encoding::UndefinedConversionError", "EncodingError"},
    {"Encoding::InvalidByteSequenceError", "EncodingError"},
    {"Encoding::ConverterNotFoundError", "EncodingError"},
    {"Encoding::CompatibilityError", "EncodingError"},
    {"ImmutableError", "FrozenError"}
  ]

  @core_includes %{"Array" => ["Enumerable"], "Hash" => ["Enumerable"], "Range" => ["Enumerable"], "Enumerator" => ["Enumerable"],
                   "String" => ["Comparable"], "Symbol" => ["Comparable"], "Numeric" => ["Comparable"]}

  @doc """
  The atom for a name that has one, or nil. Atoms are never freed and the VM
  stops at a million: a name from outside (`instance_variable_get(params[:x])`)
  that matches nothing the program has must not make one.
  """
  def existing_atom(name) do
    :erlang.binary_to_existing_atom(name)
  rescue
    ArgumentError -> nil
  end

  @doc """
  A table of the compiled program's that is rarely read, compressed: `{:z,
  binary}` (unz/1 reads it). An empty map stays as it is.
  """
  def zterm(m) when m == %{}, do: m
  def zterm(t), do: {:z, :erlang.term_to_binary(t, compressed: 6)}

  def unz({:z, b}), do: :erlang.binary_to_term(b)
  def unz(t), do: t

  def base_classes,
    do: Map.new(@hierarchy, fn {n, s} -> {n, %Klass{name: n, superclass: s, includes: Map.get(@core_includes, n, [])}} end)
  def builtin?(name), do: List.keymember?(@hierarchy, name, 0)

  # (these are the compiler's, not classes with a place in the hierarchy)
  @doc "for `defined?(X)`: a constant every program has"
  def core_const?(name), do: builtin?(name) or Map.has_key?(globals(), name) or name in ~w(ENV ARGV Errno Kernel Struct Data)

  @doc "Read-only globals: the standard streams and separators"
  def special_global("$stdout"), do: {:io, :stdio}
  def special_global("$stderr"), do: {:io, :standard_error}
  def special_global("$stdin"), do: {:io, :stdin}
  def special_global("$/"), do: "\n"
  def special_global(g) when g in ["$,", "$;"], do: nil

  # ($VERBOSE is set around code that would warn, and set back: a thread's own here)
  def special_global("$VERBOSE") do
    case :erlang.get(:rubeam_verbose) do
      {v} -> v
      _ -> false
    end
  end

  def set_verbose(v) do
    # (as Ruby keeps it: nil, false or true)
    :erlang.put(:rubeam_verbose, {if(v in [nil, false], do: v, else: true)})
    v
  end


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

  @doc "RUBY_ENGINE"
  def engine, do: "rubeam"

  # RuBEAM follows Ruby 4.1's language and core library
  @globals %{"RUBY_VERSION" => "4.1.0", "RUBY_ENGINE" => "rubeam", "RUBY_ENGINE_VERSION" => "0.1.0",
             "RUBY_PLATFORM" => "beam", "RUBY_DESCRIPTION" => "rubeam 0.1.0 (Ruby 4.1.0 compatible) [beam]", "RUBY_PATCHLEVEL" => 0, "RUBY_RELEASE_DATE" => "2026-12-25",
             "RUBY_COPYRIGHT" => "rubeam - Ruby on the BEAM",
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
             "File::SEPARATOR" => "/", "File::Separator" => "/", "File::ALT_SEPARATOR" => nil, "File::PATH_SEPARATOR" => ":", "File::NULL" => "/dev/null", "IO::NULL" => "/dev/null",
             "File::FNM_NOESCAPE" => 1, "File::FNM_PATHNAME" => 2, "File::FNM_DOTMATCH" => 4, "File::FNM_CASEFOLD" => 8, "File::FNM_EXTGLOB" => 16, "File::FNM_SYSCASE" => 0,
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
  def class_of(v), do: RuBEAM.RubyError.raise!("TypeError", "internal value leaked into Ruby code: #{Kernel.inspect(v, limit: 5, printable_limit: 80)}")

  @doc "The class Ruby code sees: an extended object's is a hidden subclass, `+C+M` (Compiler.Extends)"
  def shown_class("+" <> rest), do: rest |> :binary.split("+") |> hd()
  def shown_class(c), do: c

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
    do: RuBEAM.MethodCache.static(program, {:is_a, c, cname}, fn -> cname in ancestors(c, program) end)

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
  # (1 and 1.0 are two keys, which the VM's search takes for one. 0.0 and -0.0 are one)
  def h_pair(pairs, k) when is_number(k) do
    case List.keyfind(pairs, k, 0) do
      {k1, _} when is_float(k1) != is_float(k) -> Enum.find(pairs, fn {x, _} -> number?(x, k) end)
      pair -> pair
    end
  end

  # (`[1]` and `[1.0]`, `1..2` and `1.0..2.0` too)
  def h_pair(pairs, k) when is_list(k) or is_tuple(k) do
    case List.keyfind(pairs, k, 0) do
      {k1, _} when k1 !== k -> Enum.find(pairs, fn {x, _} -> x === k end) || zero_pair(pairs, k)
      pair -> pair
    end
  end

  def h_pair(pairs, k), do: List.keyfind(pairs, k, 0)

  defp number?(x, k), do: x == k and is_float(x) == is_float(k)

  # (`[0.0]` and `[-0.0]` are one key too, as `0.0..1.0` and `-0.0..1.0`)
  defp zero_pair(pairs, k), do: if(zero?(k), do: (k = unsigned(k); Enum.find(pairs, fn {x, _} -> unsigned(x) === k end)))
  defp zero?(k) when is_float(k), do: k == 0.0
  defp zero?([x | l]), do: zero?(x) or zero?(l)
  defp zero?({:sym, _}), do: false
  defp zero?(k) when is_tuple(k), do: zero?(Tuple.to_list(k))
  defp zero?(_), do: false
  defp unsigned(k) when is_float(k) and k == 0.0, do: 0.0
  defp unsigned([x | l]), do: [unsigned(x) | unsigned(l)]
  defp unsigned({:sym, _} = k), do: k
  defp unsigned(k) when is_tuple(k), do: k |> Tuple.to_list() |> unsigned() |> List.to_tuple()
  defp unsigned(k), do: k

  def h_get(pairs, k) do
    case h_pair(pairs, k) do
      {_, v} -> {:ok, v}
      nil -> own_get(pairs, k)
    end
  end

  # (a key that isn't there as it is: one that's eql? to it, by its own eql?)
  defp own_get(pairs, k) do
    case own_pair(pairs, k) do
      {_, v} -> {:ok, v}
      nil -> :error
    end
  end

  # (the key found is that one: `[1, a]` isn't `[1.0, a]`, which the VM's search takes for it)
  defp own_pair(pairs, k) when is_struct(k, RuBEAM.Obj) or is_list(k) do
    with {:ok, k1} <- own_key(pairs, k), do: Enum.find(pairs, fn {x, _} -> x === k1 end), else: (_ -> nil)
  end

  defp own_pair(_, _), do: nil
  defp own_key(pairs, k), do: if(RuBEAM.Equal.own?(k), do: RuBEAM.Equal.find(Enum.map(pairs, &elem(&1, 0)), k), else: :error)

  @doc "List.keyfind by Ruby's eql?"
  def h_find(pairs, k), do: h_pair(pairs, k) || own_pair(pairs, k)

  def h_key?(pairs, k), do: h_pair(pairs, k) != nil or own_get(pairs, k) != :error

  def h_put(pairs, k, v) when is_number(k) do
    case List.keyfind(pairs, k, 0) do
      nil -> pairs ++ [{k, v}]
      {^k, _} -> List.keyreplace(pairs, k, 0, {k, v})
      _ ->
        case h_pair(pairs, k) do
          nil -> pairs ++ [{k, v}]
          {k1, _} -> Enum.map(pairs, fn {x, _} = pair -> if(x === k1, do: {k1, v}, else: pair) end)
        end
    end
  end

  def h_put(pairs, k, v) when is_binary(k) or is_atom(k) do
    if List.keymember?(pairs, k, 0), do: List.keyreplace(pairs, k, 0, {k, v}), else: pairs ++ [{k, v}]
  end

  def h_put(pairs, k, v) do
    pair = h_pair(pairs, k)

    if pair != nil do
      if hd_pair?(pairs, k), do: List.keyreplace(pairs, k, 0, {k, v}), else: put_at(pairs, pair, v)
    else
      case own_pair(pairs, k) do
        nil -> pairs ++ [{k, v}]
        pair -> put_at(pairs, pair, v)
      end
    end
  end

  # (the key that's there stays, as in Ruby)
  defp put_at(pairs, {k1, _} = pair, v), do: Enum.map(pairs, &if(&1 === pair, do: {k1, v}, else: &1))

  # is the first that the VM's search finds the same, and not `[1]` for `[1.0]`
  defp hd_pair?(pairs, k), do: (case List.keyfind(pairs, k, 0) do {^k, _} -> true; _ -> false end)

  def h_delete(pairs, k) when is_number(k), do: Enum.reject(pairs, fn {x, _} -> number?(x, k) end)

  def h_delete(pairs, k) do
    case h_find(pairs, k) do
      nil -> pairs
      {k1, _} -> if(hd_pair?(pairs, k1), do: List.keydelete(pairs, k1, 0), else: Enum.reject(pairs, fn {x, _} -> x === k1 end))
    end
  end

  # --- large hashes ---
  # A pair list costs a scan per read and a copy per write: a Rack env of 60
  # keys took ~300 ns a read and ~720 ns a write, an Erlang map 53 and 75. A
  # hash that writes take past @big keys becomes {:mhash, map, keys newest
  # first}; the keys keep Ruby's insertion order. Only reads and writes by key
  # are done on it (Builtins, compiled fast paths); everything else takes it
  # as pairs (hn/1), and what a core method makes of them is a large hash again
  # when it has that many (Builtins.hsh_call). Keys compare as eql?, Ruby's: 1 and 1.0 are two.
  # A Hash with a default holds either form: {:dhash, pairs | {:mhash, …}, default} (held/1).
  @big 24
  def big, do: @big

  @doc "a large hash as {:hash, pairs}: the form every Hash method takes"
  # (`compare_by_identity`: a map whatever its size, {:mhash, map, {:id, keys}},
  # whose keys are the same only with the same contents: no eql? is asked)
  def hn({:mhash, m, {:id, rev}}), do: {:hash, mh_pairs(m, rev)}
  def hn({:mhash, m, rev}), do: {:hash, mh_pairs(m, rev)}
  def hn(h), do: h

  def mh_keys({:mhash, _, {:id, rev}}), do: :lists.reverse(rev)
  def mh_keys({:mhash, _, rev}), do: :lists.reverse(rev)

  def mh_pairs(m, rev), do: List.foldl(rev, [], fn k, acc -> [{k, :erlang.map_get(k, m)} | acc] end)

  @doc "pairs past @big as a large hash; others as they are"
  def mh({:hash, p} = h) do
    if length(p) > @big, do: mh_from(p), else: h
  end

  def mh(h), do: h

  @doc "a Hash in the form its size asks for, also one that has lost keys"
  def sized({:hash, _} = h), do: mh(h)
  def sized({:mhash, m, rev} = h) when is_list(rev) and map_size(m) <= @big, do: hn(h)
  def sized(v), do: v

  @doc "a Hash in the large form, whatever its size"
  def large({:hash, p}), do: mh_from(p)
  def large(h), do: h

  @doc "the Hash of a map and its keys, the newest first"
  def gathered(m, rev) when map_size(m) > @big, do: {:mhash, m, rev}
  def gathered(m, rev), do: {:hash, mh_pairs(m, rev)}

  @doc "the same, of `f` of each value"
  def gathered(m, rev, f) when map_size(m) > @big, do: {:mhash, :maps.map(fn _, v -> f.(v) end, m), rev}
  def gathered(m, rev, f), do: {:hash, :lists.foldl(fn k, acc -> [{k, f.(:erlang.map_get(k, m))} | acc] end, [], rev)}

  @doc "are these pairs more than a list holds?"
  def large?(pairs), do: length(pairs) > @big

  @doc "the pairs that a Hash with a default holds"
  def held(p) when is_list(p), do: p
  def held(h), do: elem(hn(h), 1)

  @doc "what a Hash with a default holds, as a Hash without one"
  def whole(p) when is_list(p), do: {:hash, p}
  def whole(h), do: h

  @doc "a function that reads these pairs, which many keys are asked of: {:ok, value} or :error"
  def finder(p), do: if(large?(p), do: (h = mh_from(p); &mh_get(h, &1)), else: &h_get(p, &1))

  @doc "what a Hash with a default holds to be this Hash"
  def holding(h) do
    case sized(h) do
      {:hash, p} -> p
      h -> h
    end
  end

  def held_size(p) when is_list(p), do: length(p)
  def held_size({:mhash, m, _}), do: map_size(m)

  # {the key, the value}, or nil
  def held_find(p, k) when is_list(p), do: h_find(p, k)
  def held_find(h, k), do: with({:ok, v} <- mh_get(h, k), do: {k, v}, else: (_ -> nil))

  def held_put(p, k, v) when is_list(p), do: holding({:hash, h_put(p, k, v)})
  def held_put(h, k, v), do: mh_put(h, k, v)

  def identity({:hash, p}) do
    {:mhash, m, rev} = mh_from(p)
    {:mhash, m, {:id, rev}}
  end

  def identity({:mhash, m, rev}) when is_list(rev), do: {:mhash, m, {:id, rev}}
  def identity(h), do: h

  @doc "what a Hash holds, also an instance of a class that extends Hash"
  def holds(%RuBEAM.Obj{ivars: %{__value__: h}}), do: holds(h)
  def holds({:hash, p}), do: p
  def holds({:dhash, p, _}), do: p
  def holds(h), do: h

  @doc "a large hash's value: {:ok, v} or :error"
  def mh_get({:mhash, m, rev}, k) do
    case m do
      %{^k => v} -> {:ok, v}
      _ when is_list(rev) -> with({:ok, k1} <- like(m, rev, k), do: {:ok, :erlang.map_get(k1, m)})
      _ -> :error
    end
  end

  # the key of a large hash, which has none that's `k`, that is eql? to it: {:ok, key} or :error
  defp like(_, _, k) when is_binary(k) or is_atom(k) or is_integer(k) or elem(k, 0) == :sym, do: :error
  defp like(m, _, k) when is_float(k), do: if(k == 0.0 and is_map_key(m, -k), do: {:ok, -k}, else: :error)

  defp like(_, rev, k) do
    with :error <- RuBEAM.Equal.find(rev, k) do
      if zero?(k), do: (k = unsigned(k); Enum.find_value(rev, :error, &(unsigned(&1) === k && {:ok, &1}))), else: :error
    end
  end

  # (0.0 and -0.0 are one key, which are two to the VM's maps)
  defp zeros?(m), do: is_map_key(m, 0.0) and is_map_key(m, -0.0)

  def mh_from(p) do
    # (one call of the VM's, unless a key is there twice: 41 pairs took 14 us, one at a time)
    m = :maps.from_list(p)
    if map_size(m) == length(p) and not zeros?(m), do: {:mhash, m, keys_reversed(p, [])}, else: mh_from_each(p)
  end

  defp keys_reversed([{k, _} | p], acc), do: keys_reversed(p, [k | acc])
  defp keys_reversed([], acc), do: acc

  @doc "`h.merge(q)`, q a Hash's pairs: as large as it gets, a large hash at once"
  # (a large one, as it is: an app's settings into each request's env)
  def merge_pairs({:mhash, m, rev}, {:mhash, m2, rev2}) when is_list(rev) and is_list(rev2) do
    all = Map.merge(m, m2)

    cond do
      zeros?(all) -> merge_each({:mhash, m, rev}, mh_pairs(m2, rev2))
      Enum.any?(rev2, &alike?/1) -> merge_pairs({:mhash, m, rev}, mh_pairs(m2, rev2))
      map_size(all) == map_size(m) + map_size(m2) -> {:mhash, all, rev2 ++ rev}
      true -> {:mhash, all, List.foldr(rev2, rev, fn k, rev -> if(is_map_key(m, k), do: rev, else: [k | rev]) end)}
    end
  end

  def merge_pairs({:hash, p}, {:mhash, _, rev} = o) when is_list(rev), do: p |> mh_from() |> merge_pairs(o) |> sized()
  def merge_pairs(h, {:mhash, _, _} = o), do: merge_pairs(h, elem(hn(o), 1))

  def merge_pairs({:hash, p}, q) do
    if length(p) + length(q) > @big,
      do: p |> mh_from() |> merge_pairs(q) |> sized(),
      else: {:hash, if(names?(q), do: merge_names(p, q), else: Enum.reduce(q, p, fn {k, v}, acc -> h_put(acc, k, v) end))}
  end

  def merge_pairs({:mhash, m, rev} = h, q) when is_list(rev) do
    # (what has an eql? of its own is looked for among the keys)
    if length(q) < 8 or Enum.any?(q, fn {k, _} -> alike?(k) end),
      do: merge_each(h, q),
      else: {:mhash, Map.merge(m, :maps.from_list(q)), Enum.reduce(q, rev, fn {k, _}, rev -> if(is_map_key(m, k), do: rev, else: [k | rev]) end)}
  end

  # Strings and Symbols, each the same key only as itself: p is copied once, not for each of them
  defp names?([{k, _} | rest]) when is_binary(k) or elem(k, 0) == :sym, do: names?(rest)
  defp names?(rest), do: rest == []

  defp merge_names([], q), do: q
  defp merge_names(p, []), do: p
  defp merge_names(p, q), do: merge_names(p, q, q, p)

  defp merge_names([{k, _} = pair | rest], q, left, p) do
    case List.keyfind(q, k, 0) do
      nil -> [pair | merge_names(rest, q, left, p)]
      {_, v} -> [{k, v} | merge_names(rest, q, left, p)]
    end
  end

  defp merge_names([], _, left, p), do: for({k, _} = pair <- left, not List.keymember?(p, k, 0), do: pair)

  # may it be another key without being the same
  defp alike?(k) when is_binary(k) or is_atom(k) or is_integer(k) or elem(k, 0) == :sym, do: false
  defp alike?(k), do: is_struct(k, RuBEAM.Obj) or is_list(k) or zero?(k)

  defp merge_each(h, q), do: Enum.reduce(q, h, fn {k, v}, h -> mh_put(h, k, v) end)

  defp mh_from_each(p) do
    {m, rev} =
      List.foldl(p, {%{}, []}, fn {k, v}, {m, rev} ->
        k = if is_float(k) and k == 0.0 and is_map_key(m, -k), do: -k, else: k
        if is_map_key(m, k), do: {Map.put(m, k, v), rev}, else: {Map.put(m, k, v), [k | rev]}
      end)

    {:mhash, m, rev}
  end

  def mh_put({:mhash, m, {:id, rev}}, k, v), do: {:mhash, Map.put(m, k, v), {:id, if(is_map_key(m, k), do: rev, else: [k | rev])}}

  def mh_put({:mhash, m, rev}, k, v) do
    case is_map_key(m, k) or like(m, rev, k) do
      true -> {:mhash, Map.put(m, k, v), rev}
      {:ok, k1} -> {:mhash, Map.put(m, k1, v), rev}
      _ -> {:mhash, Map.put(m, k, v), [k | rev]}
    end
  end

  @doc "the oldest pair of a large hash, and the hash without it"
  def mh_shift({:mhash, m, keys}) do
    {rev, id?} = if is_list(keys), do: {keys, false}, else: {elem(keys, 1), true}
    k = :lists.last(rev)
    rev = :lists.droplast(rev)
    {[k, :erlang.map_get(k, m)], {:mhash, Map.delete(m, k), if(id?, do: {:id, rev}, else: rev)}}
  end

  def mh_delete({:mhash, m, {:id, rev}} = h, k) do
    case m do
      %{^k => v} -> {{:ok, v}, {:mhash, Map.delete(m, k), {:id, :lists.delete(k, rev)}}}
      _ -> {:error, h}
    end
  end

  def mh_delete({:mhash, m, rev} = h, k) do
    case m do
      %{^k => v} -> {{:ok, v}, {:mhash, Map.delete(m, k), :lists.delete(k, rev)}}
      _ -> with({:ok, k1} <- like(m, rev, k), do: mh_delete(h, k1), else: (_ -> {:error, h}))
    end
  end

  @doc "the Hash of these [key, value]: the last value of a key, where the first was"
  def from_lists(lists), do: from_pairs(Enum.map(lists, fn [k, v] -> {k, v} end))

  def from_pairs(p) do
    cond do
      length(p) <= @big -> {:hash, if(distinct?(p), do: p, else: Enum.reduce(p, [], fn {k, v}, acc -> h_put(acc, k, v) end))}
      # (one that may be eql? to another that isn't the same)
      Enum.any?(p, fn {k, _} -> RuBEAM.Equal.own?(k) or (not is_float(k) and zero?(k)) end) -> p |> Enum.reduce({:mhash, %{}, []}, fn {k, v}, h -> mh_put(h, k, v) end) |> sized()
      true -> p |> mh_from() |> sized()
    end
  end

  defp distinct?([{k, _} | rest]), do: h_pair(rest, k) == nil and not RuBEAM.Equal.own?(k) and distinct?(rest)
  defp distinct?([]), do: true

  # (a String subclass stays what it is: Rails' SqlLiteral)
  def to_list(%RuBEAM.Obj{ivars: %{__value__: v}} = o), do: if(is_binary(v), do: [o], else: to_list(v))
  def to_list(v) when is_list(v), do: v
  def to_list(nil), do: []
  def to_list({:hash, pairs}), do: Enum.map(pairs, fn {k, v} -> [k, v] end)
  def to_list({:dhash, p, _}), do: Enum.map(held(p), fn {k, v} -> [k, v] end)
  def to_list({:mhash, _, _} = h), do: to_list(hn(h))
  def to_list({:enum, a, _}), do: a

  def to_list({:range, a, b, ex}) when is_integer(a) and is_integer(b) do
    last = if ex, do: b - 1, else: b

    cond do
      last < a -> []
      # (1.6 GB: more would take the machine's memory, and a constant of 2**64
      # numbers did, without a word)
      last - a >= 100_000_000 -> RuBEAM.RubyError.raise!("NotImplementedError", "a list of the #{last - a + 1} numbers in #{a}..#{last} is too big: go through it with each, find, take or step")
      true -> Enum.to_list(a..last//1)
    end
  end

  def to_list({:range, a, b, ex}) when is_binary(a) and is_binary(b), do: RuBEAM.Str.upto(a, b, ex)

  def to_list({:range, _, b, _}) when b in [nil, :infinity],
    do: RuBEAM.RubyError.raise!("NotImplementedError", "endless ranges can't be expanded")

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
  def describe(%Obj{class: "Object", ivars: iv}) when map_size(iv) == 0, do: "main"
  def describe(v), do: "an instance of #{shown_class(class_of(v))}"

  @doc """
  An exception's message. Kept apart from the program's variables, as an
  exception class may have an `@message` of its own; the class's name for one
  whose initialize never called super.
  """
  def exc_message(%Obj{ivars: %{__message: m}}), do: m
  def exc_message(%Obj{class: c}), do: shown_class(c)

  @doc """
  The integer a string is, by Integer()'s rules (`0x1f`, `0b11`, `017`, `1_000`),
  or :error. A base of nil goes by the prefix.
  """
  def parse_integer(s, base \\ nil)

  # (plain decimal digits, as nearly all are: 0.05 µs, not 2)
  def parse_integer(<<c, r::binary>> = s, base) when c in ?1..?9 and base in [nil, 10] and byte_size(s) <= 18, do: decimal(r, c - ?0) || spelled_integer(s, base)
  def parse_integer(<<?-, c, r::binary>> = s, base) when c in ?1..?9 and base in [nil, 10] and byte_size(s) <= 18, do: decimal(r, ?0 - c) || spelled_integer(s, base)
  def parse_integer("0", base) when base in [nil, 10], do: {:ok, 0}
  def parse_integer(s, base), do: spelled_integer(s, base)

  defp decimal(<<c, r::binary>>, n) when c in ?0..?9, do: decimal(r, if(n < 0, do: n * 10 - (c - ?0), else: n * 10 + (c - ?0)))
  defp decimal("", n), do: {:ok, n}
  defp decimal(_, _), do: nil

  defp spelled_integer(s, base) do
    case Regex.run(~r/\A\s*([-+]?)(0[xX]|0[bB]|0[oO]|0[dD]|0(?=_?\d))?(\w+)\s*\z/, s) do
      [_, sign, prefix, digits] ->
        named = case String.downcase(prefix) do "" -> nil; "0x" -> 16; "0b" -> 2; "0d" -> 10; _ -> 8 end

        cond do
          # (`0b1` in base 16 is a number: its prefix is digits)
          prefix != "" and base not in [nil, 0, named] -> digits(sign, prefix <> digits, base)
          # (after a leading 0 alone, `0_7`)
          prefix == "0" -> digits(sign, "0" <> digits, named)
          true -> digits(sign, digits, named || (base in [nil, 0] && 10) || base)
        end

      nil ->
        :error
    end
  end

  defp digits(sign, d, base) do
    if String.starts_with?(d, "_") or String.ends_with?(d, "_") or String.contains?(d, "__") do
      :error
    else
      case Integer.parse(String.replace(d, "_", ""), base) do
        {n, ""} -> {:ok, if(sign == "-", do: -n, else: n)}
        _ -> :error
      end
    end
  end

  @doc """
  The integer a string starts with, 0 when it starts with none (String#to_i
  with a base, #hex, #oct). A base of 0 goes by the prefix, and so does :oct,
  which is 8 without one.
  """
  def leading_integer(s, base) do
    [_, sign, prefix, rest] = Regex.run(~r/\A\s*([-+]?)(0[xX]|0[bB]|0[oO]|0[dD])?(.*)/s, s)
    named = case String.downcase(prefix) do "" -> nil; "0x" -> 16; "0b" -> 2; "0o" -> 8; "0d" -> 10 end

    {base, digits} =
      cond do
        base in [0, :oct] and named != nil -> {named, rest}
        base == :oct -> {8, rest}
        base == 0 -> {if(String.starts_with?(rest, "0"), do: 8, else: 10), rest}
        named == base -> {base, rest}
        true -> {base, prefix <> rest}
      end

    # (one underscore between two digits)
    n = leading(digits, base, 0, false)
    if sign == "-", do: -n, else: n
  end

  defp leading(<<c, rest::binary>>, base, n, after_digit?) do
    d = cond do c in ?0..?9 -> c - ?0; c in ?a..?z -> c - ?a + 10; c in ?A..?Z -> c - ?A + 10; true -> 99 end

    cond do
      d < base -> leading(rest, base, n * base + d, true)
      c == ?_ and after_digit? -> leading(rest, base, n, false)
      true -> n
    end
  end

  defp leading("", _base, n, _), do: n

  @doc "The message for a method r doesn't have, saying what to write instead for the ones RuBEAM can't have"
  def no_method(r, name), do: "undefined method '#{name}' for #{describe(r)}#{instead(to_string(name))}"

  defp instead("eval"),
    do: ": RuBEAM has no eval, as local variables can't be reached by name at run time. Use instance_eval(source), which doesn't see them, or send(name) to call a method"

  defp instead("binding"),
    do: ": RuBEAM has no binding, as local variables can't be reached by name at run time. Pass the values in a Hash instead (for ERB: result_with_hash)"

  defp instead(_), do: ""

  @doc "The values of `a, *b, c = v` with those for targets after the splat moved before its own."
  def mlhs_order(v, nlefts, nafter) do
    l = if is_list(v), do: v, else: [v]
    {heads, rest} = Enum.split(l, nlefts)
    {mid, last} = Enum.split(rest, max(length(rest) - nafter, 0))
    pad(heads, nlefts) ++ pad(last, nafter) ++ mid
  end

  defp pad(l, n), do: l ++ List.duplicate(nil, n - length(l))
end
