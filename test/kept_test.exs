defmodule RuBEAM.KeptTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias RuBEAM.Kept

  @source """
  require "rubeam/holder"
  require "concurrent/map"
  class Row
    include RuBEAM::Holder
    include RuBEAM::Kept
    attr_accessor :a, :other
    def initialize(a) = @a = a
  end
  class Job
    include RuBEAM::Holder
    attr_accessor :a
    def initialize(a) = @a = a
  end
  class Table
    class << self; attr_accessor :row, :rows, :job; end
  end
  def t = p(Thread.new { begin; yield; rescue NotImplementedError => e; e.message[/another thread|every thread/]; end }.value)
  t { Table.row = Row.new(1); Table.row.other = Row.new(2); nil }
  t { Table.row = Row.new(1); nil }
  Table.row.other = Row.new(2)
  Table.row.a += 10
  Table.row.other.a += 10
  t { [Table.row.a, Table.row.other.a] }
  t { Table.row.a = 3 }
  t { Table.rows = [Table.row, Row.new(3)]; Table.row = Row.new(4); nil }
  t { [Table.rows.map(&:a), Table.rows[0].other.a, Table.row.a] }
  t { Table.job = Job.new(5); nil }
  t { Table.job.a }
  Table.rows = Table.rows.take(1)
  Table.row = nil
  KEYS = Concurrent::Map.new
  t { KEYS[Row.new(6)] = 1 }
  t { KEYS.keys.map(&:a) }
  t { [Table.rows.map(&:a), Table.rows[0].other.a] }
  """

  defp kept, do: for({{:rubeam_holder, id}, %{__kept__: _}} <- :persistent_term.get(), do: id)

  # (what a class replaced and nothing else keeps goes; what another refers to stays)
  test "an object a class keeps is read by every process, and is freed once nothing keeps it" do
    before = kept()
    file = Path.join(System.tmp_dir!(), "kept_#{System.unique_integer([:positive])}.rb")
    File.write!(file, @source)
    on_exit(fn -> File.rm(file) end)
    out = capture_io(fn -> RuBEAM.CLI.run_file(file, %{mode: :compile, load_path: []}) end)

    assert out == """
           "every thread"
           nil
           [11, 12]
           "every thread"
           nil
           [[11, 3], 12, 4]
           nil
           "another thread"
           1
           [6]
           [[11], 12]
           """

    mine = kept() -- before
    assert length(mine) == 6
    gone = Kept.nobodys() -- before
    assert length(gone) == 3
    Kept.free(mine)
    assert Enum.sort(kept() -- before) == Enum.sort(mine -- gone)
    for id <- gone, do: assert(:persistent_term.get({:rubeam_holder, id}, nil) == nil)
  end

  defp row(id), do: %RuBEAM.Obj{class: "Row", mod: nil, ivars: %{__holder__: id}}

  test "one that a thread put in a class again while it was being freed is given back, with what it holds" do
    [a, b, c] = for _ <- 1..3, do: :erlang.unique_integer([:positive])
    put = fn id, st -> :persistent_term.put({:rubeam_holder, id}, Map.put(st, :__kept__, {1, %{}})) end
    put.(a, %{"@other": row(b)})
    put.(b, %{"@a": 1})
    put.(c, %{"@a": 2})
    freed = Kept.free([a, b, c])
    assert Enum.sort(Map.keys(freed)) == Enum.sort([a, b, c])
    :persistent_term.put({__MODULE__, :a_class}, [row(a)])
    on_exit(fn -> :persistent_term.erase({__MODULE__, :a_class}) end)
    Kept.give_back(freed)
    assert Kept.kept?(a) and Kept.kept?(b) and not Kept.kept?(c)
    for id <- [a, b], do: :persistent_term.erase({:rubeam_holder, id})
  end

  # (each made one, one is kept, and the others are still their threads' to change)
  @race """
  require "rubeam/holder"
  require "concurrent/map"
  class Row
    include RuBEAM::Holder
    include RuBEAM::Kept
    attr_accessor :a
    def initialize(a) = @a = a
  end
  ROWS = Concurrent::Map.new
  start = Queue.new
  threads = 8.times.map do |i|
    Thread.new do
      row = Row.new(i)
      start.pop
      won = ROWS.put_if_absent(:row, row).nil?
      begin
        row.a = 100
        won ? "changed a kept one" : :own
      rescue NotImplementedError
        won ? :kept : "can't change its own"
      end
    end
  end
  8.times { start << 1 }
  p threads.map(&:value).tally.sort_by { |_, n| n }
  """

  test "a record that wasn't first in a Concurrent::Map stays its thread's" do
    file = Path.join(System.tmp_dir!(), "kept_race_#{System.unique_integer([:positive])}.rb")
    File.write!(file, @race)
    on_exit(fn -> File.rm(file) end)
    assert capture_io(fn -> RuBEAM.CLI.run_file(file, %{mode: :compile, load_path: []}) end) == "[[:kept, 1], [:own, 7]]\n"
  end
end
