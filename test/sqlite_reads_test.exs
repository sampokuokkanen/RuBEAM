defmodule RuBEAM.SQLiteReadsTest do
  # read_step (patches/exqlite.patch): a short read on a normal scheduler, which
  # must answer as multi_step does whenever it has to move to a dirty one
  use ExUnit.Case, async: true
  alias Exqlite.Sqlite3NIF, as: NIF

  @rows "with recursive c(n) as (select 1 union all select n+1 from c where n<1000) insert into t select n, 'v'||n from c"
  # (hundreds of thousands of opcodes: over the budget)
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

  defp all(db, stmt), do: all(db, stmt, read(db, stmt), [])
  defp all(db, stmt, {:rows, rows}, acc), do: all(db, stmt, NIF.multi_step(db, stmt, 64), rows ++ acc)
  defp all(_, _, {:done, rows}, acc), do: Enum.reverse(rows ++ acc)

  test "short reads, and more rows than a chunk", %{a: a} do
    one = prepare(a, "select v from t where id = 3")
    many = prepare(a, "select id from t order by id")

    for _ <- 1..2 do
      assert read(a, one) == {:done, [["v3"]]}
      assert all(a, many) == Enum.map(1..1000, &[&1])
    end
  end

  test "a read over its budget starts over: every row once", %{a: a} do
    long = prepare(a, @long)
    for _ <- 1..2, do: assert(read(a, long) == {:done, [[100_000]]})

    some = prepare(a, "with recursive c(n) as (select 1 union all select n+1 from c where n<30000) select n from c where n < 4 or n = 30000")
    assert all(a, some) == [[1], [2], [3], [30_000]]
  end

  test "a long read leaves the open transaction as it was", %{a: a, b: b} do
    :ok = NIF.execute(a, "begin; insert into t values (5000, 'x')")
    assert read(a, prepare(a, @long)) == {:done, [[100_000]]}
    :ok = NIF.execute(a, "commit")
    assert read(b, prepare(b, "select v from t where id = 5000")) == {:done, [["x"]]}
  end

  test "a statement that writes", %{a: a, b: b} do
    assert read(a, prepare(a, "insert into t values (6000, 'y') returning id")) == {:done, [[6000]]}
    assert read(b, prepare(b, "select v from t where id = 6000")) == {:done, [["y"]]}
  end

  test "a locked database is waited for, as long as the timeout", %{a: a, b: b} do
    stmt = prepare(b, "select v from t where id = 3")
    :ok = NIF.execute(a, "begin exclusive")

    NIF.set_busy_timeout(b, 100)
    {us, result} = :timer.tc(fn -> read(b, stmt) end)
    assert result == :busy
    assert us >= 90_000

    NIF.set_busy_timeout(b, 30_000)
    reader = Task.async(fn -> read(b, stmt) end)
    Process.sleep(20)
    :ok = NIF.execute(a, "commit")
    assert Task.await(reader, 40_000) == {:done, [["v3"]]}
  end

  test "errors", %{a: a, b: b} do
    assert {:error, "integer overflow"} = read(a, prepare(a, "select abs(-9223372036854775808)"))
    stmt = prepare(a, "select 1")
    assert_raise ErlangError, ~r/cross_connection_call/, fn -> read(b, stmt) end
  end

  test "a connection many processes use at once", %{a: a} do
    short = prepare(a, "select v from t where id = 7")
    long = prepare(a, @long)

    results =
      1..100
      |> Task.async_stream(fn i -> if rem(i, 20) == 0, do: read(a, long), else: read(a, short) end, max_concurrency: 20, timeout: 60_000)
      |> Enum.frequencies()

    assert results == %{{:ok, {:done, [["v7"]]}} => 95, {:ok, {:done, [[100_000]]}} => 5}
  end
end
