defmodule RuBEAM.Native.SQLite do
  require RuBEAM.PD, as: PD
  @moduledoc """
  The sqlite3 gem's C extension (`sqlite3_native`), on exqlite's NIF
  (`Exqlite.Sqlite3NIF`, with the SQLite amalgamation it bundles). The Ruby
  half is shims/sqlite3.rb; the gem's own Ruby files (Database, Statement,
  Pragmas, ResultSet, errors) run on top unchanged.

  Handles are the NIF's resources: a database or statement keeps its native
  state (cursor position, transaction) however many copies of the Ruby object
  exist.

  Errors raise the gem's exception classes, picked from SQLite's message
  (exqlite reports messages, not result codes).
  """

  alias RuBEAM.RubyError
  alias Exqlite.Sqlite3NIF, as: NIF

  @build Mix.Project.build_path()
  @so Path.join([@build, "lib", "exqlite", "priv", "sqlite3_nif.so"])
  @beam Path.join([@build, "lib", "exqlite", "ebin", "Elixir.Exqlite.Sqlite3NIF.beam"])
  @external_resource @so
  @external_resource @beam
  @so_bin File.read!(@so)
  @beam_bin File.read!(@beam)

  # --- loading ----------------------------------------------------------

  defp nif!, do: RuBEAM.Native.Carried.load!(:exqlite, NIF, "sqlite3_nif.so", @so_bin, @beam_bin)

  # --- module functions -------------------------------------------------

  def libversion do
    case :persistent_term.get({__MODULE__, :version}, nil) do
      nil ->
        db = open(":memory:", 6)
        [v] = query_row(db, "select sqlite_version()")
        close(db)
        :persistent_term.put({__MODULE__, :version}, v)
        v

      v ->
        v
    end
  end

  def version_number do
    [a, b, c] = libversion() |> String.split(".") |> Enum.take(3) |> Enum.map(&String.to_integer/1)
    a * 1_000_000 + b * 1000 + c
  end

  # --- Database ---------------------------------------------------------

  # serialized mode (FULLMUTEX): a connection may be used from several BEAM
  # processes; extended result codes for precise errors
  @fullmutex 0x00010000

  def open(path, flags) do
    nif!()

    case NIF.open(path, Bitwise.bor(flags, @fullmutex)) do
      {:ok, db} -> (put_state(db, :file, file(path)); db)
      {:error, reason} -> raise_error(reason, "CantOpenException")
    end
  end

  # the file writers queue for; nil: a database only this connection sees
  defp file(path) do
    [name | params] = path |> String.replace_prefix("file:", "") |> String.split("?")
    if name in ["", ":memory:"] or Enum.any?(params, &(&1 =~ "mode=memory")), do: nil, else: {:sqlite_writer, Path.expand(name)}
  end

  # --- one writer at a time ---------------------------------------------
  # SQLite lets one connection write; the others wait in its busy handler, each
  # on one of the VM's few I/O threads. With as many waiting as there are
  # threads, the writer has none left to commit on, and all stand still until
  # their timeouts. So writers wait here instead, as processes, which takes no
  # thread; the busy handler is left for other programs' writes. The wait is
  # as long as the connection's busy timeout, and ends in the same error.

  # The files this process may write, by connection: from BEGIN IMMEDIATE, or the
  # first write, to the transaction's end.
  @writing {__MODULE__, :writing}

  # what exqlite waits unless told otherwise. (SQLite's own default is not to wait.
  # CRuby's threads rarely notice, as they run Ruby one at a time; these don't.)
  @busy_timeout 2000

  defp as_writer(db, sql, fun) do
    held = PD.get(@writing) || %{}
    file = if not is_map_key(held, db) and writes?(sql), do: get_state(db, :file, nil)

    cond do
      is_map_key(held, db) ->
        try do
          fun.()
        rescue
          # (some errors roll the transaction back)
          e -> (wrote(db); reraise(e, __STACKTRACE__))
        else
          # (a COMMIT or ROLLBACK that succeeded has ended it: no need to ask)
          v -> (if ends?(sql), do: if(single?(sql), do: let_go(db), else: wrote(db)); v)
        end

      file != nil ->
        if not RuBEAM.Native.Lock.acquire(file, get_state(db, :busy_timeout, @busy_timeout)),
          do: RubyError.raise!("SQLite3::BusyException", "database is locked")

        undo_dead_writer(file)
        :ets.insert(table(), {{:writer, file}, db})
        PD.put(@writing, Map.put(held, db, file))
        try do
          fun.()
        rescue
          e -> (wrote(db); reraise(e, __STACKTRACE__))
        else
          # (after a BEGIN there's a transaction: no need to ask)
          v -> (if not (word(sql) == "BEGIN" and single?(sql)), do: wrote(db); v)
        end

      true ->
        fun.()
    end
  end

  # A writer that died (Thread#kill) let go of its turn, but SQLite's own lock is its
  # connection's, which closes when every process that ever had it has collected its
  # garbage: until then each write was "database is locked". It never took its name
  # off, so the next writer ends its transaction.
  defp undo_dead_writer(file) do
    with [{_, db}] <- :ets.lookup(table(), {:writer, file}) do
      if not closed(db) and transaction_active(db), do: NIF.execute(db, "ROLLBACK")
    end
  end

  # the next writer's turn, unless this one's transaction goes on
  defp wrote(db), do: if(closed(db) or not transaction_active(db), do: let_go(db))

  defp let_go(db) do
    with %{^db => file} = held <- PD.get(@writing) do
      PD.put(@writing, Map.delete(held, db))
      :ets.delete(table(), {:writer, file})
      RuBEAM.Native.Lock.release(file)
    end

    nil
  end

  @doc "For a connection given up as it is, maybe in a transaction."
  def let_go_all, do: Enum.each(PD.get(@writing) || %{}, fn {db, _} -> let_go(db) end)

  # one statement, for all that can be told without parsing it
  defp single?(sql), do: not (sql =~ ~r/;\s*\S/)

  defp ends?(sql) do
    case word(sql) do
      w when w in ["COMMIT", "END"] -> true
      # (ROLLBACK TO a savepoint goes on)
      "ROLLBACK" -> not (sql =~ ~r/\brollback\s+(transaction\s+)?to\b/i)
      _ -> false
    end
  end

  defp writes?(sql) do
    case word(sql) do
      w when w in ["SELECT", "PRAGMA", "EXPLAIN", "SAVEPOINT", "RELEASE", "COMMIT", "END", "ROLLBACK", "ATTACH", "DETACH", "VALUES", ""] -> false
      "BEGIN" -> sql =~ ~r/\A\W*begin\s+(immediate|exclusive)/i
      "WITH" -> sql =~ ~r/\b(insert|update|delete|replace)\b/i
      _ -> true
    end
  end

  # the statement's first word
  defp word(<<c, rest::binary>>) when c in [?\s, ?\t, ?\n, ?\r, ?(, ?;], do: word(rest)
  defp word("/*" <> rest), do: rest |> String.split("*/", parts: 2) |> Enum.at(1, "") |> word()
  defp word("--" <> rest), do: rest |> String.split("\n", parts: 2) |> Enum.at(1, "") |> word()
  defp word(sql), do: word(sql, 0)
  defp word(sql, n) do
    case sql do
      <<_::binary-size(^n), c, _::binary>> when c in ?a..?z or c in ?A..?Z -> word(sql, n + 1)
      _ -> sql |> binary_part(0, n) |> String.upcase(:ascii)
    end
  end

  def close(db) do
    if not closed(db) do
      if stmt = get_state(db, :total_changes, nil), do: NIF.release(db, stmt)
      forget_texts(db)
      :ets.delete(table(), {db, :total_changes})
      ok!(NIF.close(db))
      if pid = get_state(db, :functions, nil), do: send(pid, :stop)
      :ets.delete(table(), {db, :functions})
      put_state(db, :closed, true)
      let_go(db)
    end

    nil
  end

  def closed(db), do: get_state(db, :closed, false)

  def execute(db, sql) do
    not_inside!(db)
    as_writer(db, sql, fn -> ok!(NIF.execute(db, sql)) end)
  end

  def changes(db), do: value!(NIF.changes(db))

  # (asked around every query: its statement is kept with the connection)
  def total_changes(db) do
    stmt =
      case get_state(db, :total_changes, nil) do
        nil -> tap(prepare(db, "select total_changes()"), &put_state(db, :total_changes, &1))
        stmt -> stmt
      end

    [n] = step(db, stmt)
    drop_rows(stmt)
    ok!(NIF.reset(stmt))
    n
  end

  def last_insert_rowid(db), do: value!(NIF.last_insert_rowid(db))

  def transaction_active(db) do
    case NIF.transaction_status(db) do
      {:ok, :transaction} -> true
      _ -> false
    end
  end

  def busy_timeout(db, ms), do: (put_state(db, :busy_timeout, ms); ok!(NIF.set_busy_timeout(db, ms)))

  def interrupt(db), do: ok!(NIF.interrupt(db))

  def errmsg(db), do: NIF.errmsg(db)

  # --- Statement --------------------------------------------------------

  def prepare(db, sql) do
    not_inside!(db)
    if closed(db), do: RubyError.raise!("SQLite3::Exception", "cannot use a closed database")

    case NIF.prepare(db, sql) do
      {:ok, stmt} -> stmt
      {:error, reason} -> raise_error(reason, "SQLException", sql)
    end
  end

  # (the statement's closed flag is the Ruby object's: nothing is kept for a
  # finalized statement)
  def finalize(db, stmt) do
    drop_rows(stmt)
    ok!(NIF.release(db, stmt))
    :ets.delete(table(), {stmt, :done})
    :ets.delete(table(), {stmt, :columns})
    nil
  end

  def done(stmt), do: get_state(stmt, :done, false)

  def reset(stmt) do
    drop_rows(stmt)
    ok!(NIF.reset(stmt))
    put_state(stmt, :done, false)
    nil
  end

  def blob(s), do: {:blob, s}

  def bind_parameter_count(stmt), do: NIF.bind_parameter_count(stmt)

  # key: a 1-based index, or a parameter name (`:name`, `$name`, `@name`;
  # a bare name means `:name`)
  def bind(stmt, key, value) do
    idx =
      case key do
        i when is_integer(i) -> i
        name -> param_index(stmt, name)
      end

    if idx == 0, do: RubyError.raise!("SQLite3::Exception", "no such bind parameter '#{key_name(key)}'")

    res =
      case value do
        nil -> NIF.bind_null(stmt, idx)
        true -> NIF.bind_integer(stmt, idx, 1)
        false -> NIF.bind_integer(stmt, idx, 0)
        i when is_integer(i) and i >= -9_223_372_036_854_775_808 and i <= 9_223_372_036_854_775_807 -> NIF.bind_integer(stmt, idx, i)
        i when is_integer(i) -> NIF.bind_text(stmt, idx, Integer.to_string(i))
        f when is_float(f) -> NIF.bind_float(stmt, idx, f)
        s when is_binary(s) -> NIF.bind_text(stmt, idx, s)
        {:sym, s} -> NIF.bind_text(stmt, idx, s)
        {:blob, b} -> NIF.bind_blob(stmt, idx, b)
        other -> RubyError.raise!("TypeError", "can't bind #{RuBEAM.Values.describe(other)} to a SQL parameter")
      end

    # the bind NIFs return SQLite's result code
    case res do
      0 -> nil
      :ok -> nil
      25 -> RubyError.raise!("SQLite3::RangeException", "column index out of range")
      rc when is_integer(rc) -> raise_error(NIF.errmsg(stmt) || NIF.errstr(rc), "SQLException")
      {:error, reason} -> raise_error(reason, "RangeException")
    end
  end

  defp param_index(stmt, name) do
    name = key_name(name)
    name = if String.starts_with?(name, [":", "$", "@", "?"]), do: name, else: ":" <> name
    NIF.bind_parameter_index(stmt, name)
  end

  defp key_name({:sym, s}), do: s
  defp key_name(s) when is_binary(s), do: s
  defp key_name(other), do: inspect(other)

  @doc "The next row (a list of values), or nil when the statement is done"
  def step(db, stmt) do
    if done(stmt), do: nil, else: do_step(db, stmt)
  end

  # Rows come from SQLite a chunk at a time (each NIF call here runs on a dirty
  # scheduler, so one per row costs more than the row): the rest of the chunk
  # waits in the stepping process until the next steps or a reset.
  @chunk 64

  defp do_step(db, stmt) do
    case PD.get({__MODULE__, :rows, stmt}) do
      {[row | rest], last?} ->
        PD.put({__MODULE__, :rows, stmt}, {rest, last?})
        row

      {[], true} ->
        PD.delete({__MODULE__, :rows, stmt})
        put_state(stmt, :done, true)
        # (a COMMIT may come this way too)
        if is_map_key(PD.get(@writing) || %{}, db), do: wrote(db)
        nil

      _ ->
        case NIF.multi_step(db, stmt, @chunk) do
          {:rows, rows} -> PD.put({__MODULE__, :rows, stmt}, {:lists.reverse(rows), false})
          {:done, rows} -> PD.put({__MODULE__, :rows, stmt}, {:lists.reverse(rows), true})
          :busy -> RubyError.raise!("SQLite3::BusyException", "database is locked")
          {:error, reason} -> raise_error(reason, "SQLException")
        end

        do_step(db, stmt)
    end
  end

  defp drop_rows(stmt), do: PD.delete({__MODULE__, :rows, stmt})

  @doc """
  BEGIN, COMMIT and the like in one call: prepared, stepped and finalized one by
  one, they were a third of what an insert took. Whether `sql` was one.
  """
  def command(db, sql) do
    if word(sql) in ["BEGIN", "COMMIT", "ROLLBACK", "SAVEPOINT", "RELEASE"] do
      if closed(db), do: RubyError.raise!("SQLite3::Exception", "cannot use a closed database")
      execute(db, sql)
      true
    else
      false
    end
  end

  @doc """
  A whole query on a statement, for the Active Record adapter's perform_query:
  reset, bind, every row, and the rows it changed, as [columns, rows,
  affected]. Done in Ruby, it was about eight NIF calls on dirty schedulers
  (total_changes alone is two, asked before and after) and 40 µs; here it is
  two calls for a SELECT, which can't change rows. Binds other than plain values
  (a SQLite3::Blob, a Hash of named ones) answer nil: Ruby runs them.
  """
  def run(db, stmt, binds, sql) do
    not_inside!(db)
    if select?(sql), do: run(db, stmt, binds, sql, true), else: as_writer(db, sql, fn -> run(db, stmt, binds, sql, false) end)
  end

  defp run(db, stmt, binds, sql, readonly) do
    if Enum.all?(binds, &plain_bind?/1) do
      # (an INSERT, UPDATE or DELETE always sets SQLite's count of changed rows;
      # after anything else that count is an earlier statement's)
      counted = not readonly and word(sql) in ["INSERT", "UPDATE", "DELETE", "REPLACE"]
      before = if readonly or counted, do: 0, else: total_changes(db)
      drop_rows(stmt)
      # A statement that ran to its end is reset already (exqlite's multi_step
      # does it), so only one left partway needs the call. It's worth asking:
      # each call here goes to a dirty scheduler, asleep unless a query ran in
      # the last few µs, and waking it takes 5-15 µs.
      reset? = done(stmt)
      if not reset?, do: ok!(NIF.reset(stmt))
      bind_all(stmt, binds, 1)
      # (without RETURNING, these have none)
      cols = if counted and not (sql =~ ~r/returning/i), do: [], else: columns(db, stmt)
      # (a short read runs on this scheduler: no dirty one to wake. What isn't
      # short, or can't be sure to be, moves there by itself: patches/exqlite.patch)
      first = if readonly, do: NIF.read_step(db, stmt, @chunk), else: NIF.multi_step(db, stmt, @chunk)
      rows = stepped(first, db, stmt, [])
      if not (reset? and elem(first, 0) == :done), do: put_state(stmt, :done, true)

      affected =
        cond do
          readonly -> 0
          counted -> value!(NIF.changes(db))
          total_changes(db) > before -> value!(NIF.changes(db))
          true -> 0
        end

      [cols, if(cols == [], do: [], else: rows), affected]
    else
      nil
    end
  end

  # (at most so many a connection, then all are dropped: SQL with values written
  # into it is seldom the same twice, and long SQL is mostly that)
  @texts 64
  @text_bytes 4000

  @doc """
  A SELECT given as text: [columns, rows], or nil for what run/4 doesn't take. Its
  statement is kept with the connection for the next time: preparing, naming the
  columns and closing it cost more than a short query itself. SQLite prepares a
  kept statement again when the schema has changed, so the names are asked for
  after each run and not kept.
  """
  def query(db, sql, binds) do
    if byte_size(sql) <= @text_bytes and select?(sql) and Enum.all?(binds, &plain_bind?/1) do
      stmt = text(db, sql)
      [_, rows, _] = run(db, stmt, binds, sql, true)

      # (in memory: no dirty scheduler to wake for them, patches/exqlite.patch)
      case NIF.column_names(db, stmt) do
        {:ok, cols} -> [cols, rows]
        {:error, reason} -> raise_error(reason, "SQLException")
      end
    end
  end

  defp text(db, sql) do
    case get_state(db, {:text, sql}, nil) do
      nil ->
        kept = get_state(db, :texts, [])
        if length(kept) >= @texts, do: forget_texts(db)
        stmt = prepare(db, sql)
        put_state(db, {:text, sql}, stmt)
        put_state(db, :texts, [sql | get_state(db, :texts, [])])
        stmt

      stmt ->
        stmt
    end
  end

  defp forget_texts(db) do
    for sql <- get_state(db, :texts, []), stmt = get_state(db, {:text, sql}, nil) do
      :ets.delete(table(), {db, {:text, sql}})
      finalize(db, stmt)
    end

    :ets.delete(table(), {db, :texts})
  end

  defp plain_bind?(v),
    do: v == nil or is_boolean(v) or is_integer(v) or is_float(v) or is_binary(v) or match?({:sym, _}, v)

  defp bind_all(_stmt, [], _i), do: :ok
  defp bind_all(stmt, [v | rest], i), do: (bind(stmt, i, v); bind_all(stmt, rest, i + 1))

  defp step_all(db, stmt, acc), do: stepped(NIF.multi_step(db, stmt, @chunk), db, stmt, acc)

  defp stepped(result, db, stmt, acc) do
    case result do
      {:rows, rows} ->
        # (partway, should this process be killed before the rest)
        if acc == [], do: put_state(stmt, :done, false)
        step_all(db, stmt, rows ++ acc)

      {:done, rows} -> :lists.reverse(rows ++ acc)
      :busy -> RubyError.raise!("SQLite3::BusyException", "database is locked")
      {:error, reason} -> raise_error(reason, "SQLException")
    end
  end

  # a statement that can't change rows: SQLite has no SELECT with side effects
  # here (Ruby functions can't be defined on a connection)
  defp select?(<<"SELECT", _::binary>>), do: true
  defp select?(<<c, rest::binary>>) when c in [?\s, ?\t, ?\n, ?\r, ?(], do: select?(rest)
  defp select?(<<s::binary-size(6), _::binary>>), do: String.upcase(s, :ascii) == "SELECT"
  defp select?(_), do: false

  def columns(db, stmt) do
    case get_state(stmt, :columns, nil) do
      nil ->
        case NIF.columns(db, stmt) do
          {:ok, cols} -> (put_state(stmt, :columns, cols); cols)
          {:error, reason} -> raise_error(reason, "SQLException")
        end

      cols ->
        cols
    end
  end

  # --- handle state -----------------------------------------------------
  # done / closed flags and column names per handle, shared by every process
  # (a connection is opened at boot and used by request processes): an ETS
  # table owned by a process that lives as long as the node

  defp table do
    case :persistent_term.get({__MODULE__, :table}, nil) do
      nil ->
        :global.trans({{__MODULE__, :table}, self()}, fn ->
          case :persistent_term.get({__MODULE__, :table}, nil) do
            nil ->
              me = self()

              owner =
                spawn(fn ->
                  t = :ets.new(__MODULE__, [:set, :public, read_concurrency: true, write_concurrency: true])
                  send(me, {:table, t})
                  Process.sleep(:infinity)
                end)

              t = receive do: ({:table, t} -> t)
              _ = owner
              :persistent_term.put({__MODULE__, :table}, t)
              t

            t ->
              t
          end
        end)

      t ->
        t
    end
  end

  defp get_state(ref, k, default) do
    case :ets.lookup(table(), {ref, k}) do
      [{_, v}] -> v
      [] -> default
    end
  end

  defp put_state(ref, k, v), do: :ets.insert(table(), {{ref, k}, v})

  # --- helpers ----------------------------------------------------------

  defp query_row(db, sql) do
    stmt = prepare(db, sql)

    try do
      step(db, stmt)
    after
      NIF.release(db, stmt)
    end
  end

  defp ok!(:ok), do: nil
  defp ok!({:error, reason}), do: raise_error(reason, "SQLException")

  defp value!({:ok, v}), do: v
  defp value!({:error, reason}), do: raise_error(reason, "SQLException")
  defp value!(v), do: v

  # SQLite's message -> the gem's exception class (what its C layer derives
  # from the result code)
  @classes [
    {~r/constraint failed|may not be NULL|is not unique|are not unique/i, "ConstraintException"},
    {~r/database table is locked/i, "LockedException"},
    {~r/database is locked|database is busy/i, "BusyException"},
    {~r/readonly database/i, "ReadOnlyException"},
    {~r/interrupted/i, "InterruptException"},
    {~r/unable to open|cannot open|database_open_failed|invalid_filename/i, "CantOpenException"},
    {~r/disk I\/O error/i, "IOException"},
    {~r/malformed|corrupt/i, "CorruptException"},
    {~r/file is not a database/i, "NotADatabaseException"},
    {~r/too big/i, "TooBigException"},
    {~r/datatype mismatch/i, "MismatchException"},
    {~r/bad parameter or other API misuse|library routine called out of sequence/i, "MisuseException"},
    {~r/column index out of range|bind or column index out of range/i, "RangeException"},
    {~r/connection_closed|invalid_connection/i, "MisuseException"}
  ]

  # --- functions in Ruby --------------------------------------------------

  @raised "rubeam function raised "

  @doc """
  `define_function`: SQLite calls the block in the middle of a query, while the
  process that asked waits in the NIF, so another one runs it: one a connection, which ends
  when the connection is closed (patches/exqlite.patch, exqlite_call_function). As in
  a thread, the block has copies of what it uses. The connection is taken until it's done, so
  a query on it from the block would wait for itself: that raises.
  """
  def define_function(db, name, arity, flags, blk) do
    pid =
      case get_state(db, :functions, nil) do
        nil -> tap(spawn(fn -> functions(%{}) end), &put_state(db, :functions, &1))
        pid -> pid
      end

    RuBEAM.Native.SharedMap.share(blk)
    id = :erlang.unique_integer([:positive]) |> rem(2_000_000_000)
    send(pid, {:define, id, db, blk})
    ok!(NIF.define_function(db, name, arity, flags, pid, id))
    nil
  end

  defp functions(blocks) do
    receive do
      {:define, id, db, blk} ->
        functions(Map.put(blocks, id, {db, blk}))

      {:sqlite_function, call, id, args} ->
        {db, blk} = Map.fetch!(blocks, id)
        PD.put({__MODULE__, :inside}, db)
        NIF.function_answer(call, function_value(blk, args))
        functions(blocks)

      :stop ->
        :ok
    end
  end

  defp function_value(blk, args) do
    case RuBEAM.Interpreter.call_block(blk, args, nil) do
      v when is_nil(v) or is_float(v) -> {:ok, v}
      # (the gem gives SQLite what isn't a Fixnum as a float)
      v when is_integer(v) and v in -0x4000000000000000..0x3FFFFFFFFFFFFFFF -> {:ok, v}
      v when is_integer(v) -> {:ok, v * 1.0}
      v when is_binary(v) -> {:ok, if(String.valid?(v), do: v, else: {:blob, v})}
      %RuBEAM.Obj{ivars: %{__value__: v}} when is_binary(v) -> {:ok, v}
      v -> RubyError.raise!("RuntimeError", "can't return #{RuBEAM.Values.class_of(v)}")
    end
  rescue
    e in RubyError -> function_raised(e.value)
    e -> function_raised(%RuBEAM.Obj{class: "StandardError", ivars: %{__message: Exception.message(e)}})
  catch
    _, _ -> function_raised(%RuBEAM.Obj{class: "LocalJumpError", ivars: %{__message: "break from proc-closure"}})
  end

  # (SQLite passes on a text: which exception it was is kept under it)
  defp function_raised(e) do
    n = Integer.to_string(:erlang.unique_integer([:positive]))
    put_state(:raised, n, e)
    {:error, @raised <> n}
  end

  defp not_inside!(db) do
    if PD.get({__MODULE__, :inside}) == db,
      do: RubyError.raise!("NotImplementedError", "a query on the connection that is running this SQL function isn't supported by RuBEAM: it would wait for itself. Use another connection, or pass the function what it needs")
  end

  defp raise_error(reason, default, sql \\ nil)

  defp raise_error(@raised <> n, _, _) do
    [{key, e}] = :ets.lookup(table(), {:raised, n})
    :ets.delete(table(), key)
    raise RubyError, value: e
  end

  defp raise_error(reason, default, _sql) do
    msg =
      case reason do
        a when is_atom(a) -> Atom.to_string(a)
        s when is_binary(s) -> s
        other -> inspect(other)
      end

    msg = if msg == "connection_closed", do: "cannot use a closed database", else: msg
    klass = Enum.find_value(@classes, default, fn {re, k} -> if Regex.match?(re, msg), do: k end)
    RubyError.raise!("SQLite3::" <> klass, msg)
  end
end
