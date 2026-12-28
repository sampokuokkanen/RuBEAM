defmodule RuBEAM.SQLiteReadsTest do
  # read_step (patches/exqlite.patch): a short read on a normal scheduler, which
  # must answer as multi_step does whenever it has to move to a dirty one
  use ExUnit.Case, async: true
  alias Exqlite.Sqlite3NIF, as: NIF

  @rows "with recursive c(n) as (select 1 union all select n+1 from c where n<1000) insert into t select n, 'v'||n from c"
  # (hundreds of thousands of opcodes: over the 0.2 ms)
  @long "with recursive c(n) as (select 1 union all select n+1 from c where n<100000) select count(*) from c"

  setup do
    path = Path.join(System.tmp_dir!(), "rubeam-reads-#{System.unique_integer([:positive])}.db")
    on_exit(fn -> File.rm(path) end)
    [a, b] = for _ <- 1..2, do: open(path)
    :ok = NIF.execute(a, "create table t(id integer primary key, v text); " <> @rows)
    %{a: a, b: b}
  end

  # (read, write, create, serialized: as RuBEAM.Native.SQLite opens one)
  defp open(path), do: ({:ok, db} = NIF.open(path, 0x10006); db)
  defp prepare(db, sql), do: ({:ok, stmt} = NIF.prepare(db, sql); stmt)
  defp read(db, stmt), do: NIF.read_step(db, stmt, 64)

  # (to the end, as RuBEAM.Native.SQLite reads: on a busy machine read_step's
  # time can be over between a row and learning that it's the last)
  defp all(db, stmt), do: all(db, stmt, read(db, stmt), [])
  defp all(db, stmt, {:rows, rows}, acc), do: all(db, stmt, NIF.multi_step(db, stmt, 64), rows ++ acc)
  defp all(_, _, {:done, rows}, acc), do: Enum.reverse(rows ++ acc)

  test "short reads, and more rows than a chunk", %{a: a} do
    one = prepare(a, "select v from t where id = 3")
    many = prepare(a, "select id from t order by id")

    for _ <- 1..2 do
      assert all(a, one) == [["v3"]]
      assert all(a, many) == Enum.map(1..1000, &[&1])
    end
  end

  test "column names: as `columns` gives them, before and after a schema change, and in a connection in use", %{a: a, b: b} do
    stmt = prepare(a, "select * from t where id = 1")
    assert NIF.column_names(a, stmt) == {:ok, ["id", "v"]}
    assert NIF.column_names(a, prepare(a, "delete from t where id = -1")) == {:ok, []}

    :ok = NIF.execute(b, "alter table t add column \"é w\" text")
    all(a, stmt)
    assert NIF.column_names(a, stmt) == {:ok, ["id", "v", "é w"]}
    assert NIF.column_names(a, stmt) == NIF.columns(a, stmt)

    # (waits its turn on a dirty scheduler)
    long = prepare(a, @long)
    running = Task.async(fn -> NIF.multi_step(a, long, 64) end)
    for _ <- 1..200, do: assert(NIF.column_names(a, stmt) == {:ok, ["id", "v", "é w"]})
    assert Task.await(running) == {:done, [[100_000]]}

    assert NIF.column_names(b, stmt) |> catch_error()
    :ok = NIF.release(a, stmt)
    assert {:error, _} = NIF.column_names(a, stmt)
  end

  test "a read out of time starts over: every row once", %{a: a} do
    long = prepare(a, @long)
    for _ <- 1..2, do: assert(all(a, long) == [[100_000]])

    some = prepare(a, "with recursive c(n) as (select 1 union all select n+1 from c where n<30000) select n from c where n < 4 or n = 30000")
    assert all(a, some) == [[1], [2], [3], [30_000]]
  end

  test "a statement whose runs are long and short", %{a: a} do
    stmt = prepare(a, "with recursive c(n) as (select 1 union all select n+1 from c where n < ?) select count(*) from c")

    # (after a long run, the next 64 start on a dirty scheduler)
    for n <- [100_000] ++ List.duplicate(3, 70) ++ [100_000, 3] do
      NIF.bind_integer(stmt, 1, n)
      assert all(a, stmt) == [[n]]
    end
  end

  test "a long read leaves the open transaction as it was", %{a: a, b: b} do
    :ok = NIF.execute(a, "begin; insert into t values (5000, 'x')")
    assert all(a, prepare(a, @long)) == [[100_000]]
    :ok = NIF.execute(a, "commit")
    assert all(b, prepare(b, "select v from t where id = 5000")) == [["x"]]
  end

  test "a statement that writes", %{a: a, b: b} do
    assert all(a, prepare(a, "insert into t values (6000, 'y') returning id")) == [[6000]]
    assert all(b, prepare(b, "select v from t where id = 6000")) == [["y"]]
  end

  test "a locked database is waited for, as long as the timeout", %{a: a, b: b} do
    stmt = prepare(b, "select v from t where id = 3")
    :ok = NIF.execute(a, "begin exclusive")

    NIF.set_busy_timeout(b, 100)
    {us, result} = :timer.tc(fn -> read(b, stmt) end)
    assert result == :busy
    assert us >= 90_000

    NIF.set_busy_timeout(b, 30_000)
    reader = Task.async(fn -> all(b, stmt) end)
    Process.sleep(20)
    :ok = NIF.execute(a, "commit")
    assert Task.await(reader, 40_000) == [["v3"]]
  end

  test "errors", %{a: a, b: b} do
    assert {:error, "integer overflow"} = read(a, prepare(a, "select abs(-9223372036854775808)"))
    stmt = prepare(a, "select 1")
    assert_raise ErlangError, ~r/cross_connection_call/, fn -> read(b, stmt) end
  end

  test "a connection many processes use at once", %{a: a} do
    # (a statement each: on a busy machine a read may stop between two rows, and
    # another process stepping the same statement would get the rest)
    results =
      1..100
      |> Task.async_stream(fn i -> all(a, prepare(a, if(rem(i, 20) == 0, do: @long, else: "select v from t where id = 7"))) end, max_concurrency: 20, timeout: 60_000)
      |> Enum.frequencies()

    assert results == %{{:ok, [["v7"]]} => 95, {:ok, [[100_000]]} => 5}
  end
end
