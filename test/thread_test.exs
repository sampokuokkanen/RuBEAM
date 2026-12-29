defmodule RuBEAM.ThreadTest do
  use ExUnit.Case, async: true
  alias RuBEAM.Native.Thread

  # what a join that timed out keeps until the thread's answer is read
  defp left do
    {:messages, messages} = Process.info(self(), :messages)
    {messages, for({{:rubeam_thread_asked, _} = k, _} <- Process.get(), do: k)}
  end

  defp waiting(ms), do: fn _ -> Process.sleep(ms); 7 end

  test "kill of a thread that finished after a join gave up: nothing is left, and it has its value" do
    pid = Thread.start(waiting(50), [])
    assert Thread.join(pid, 1) == nil
    Process.sleep(200)
    refute Thread.alive(pid)
    Thread.kill(pid)
    assert left() == {[], []}
    assert Thread.join(pid, nil) == [7]
  end

  test "kill of one still running" do
    pid = Thread.start(waiting(60_000), [])
    assert Thread.join(pid, 1) == nil
    Thread.kill(pid)
    assert left() == {[], []}
    assert Thread.join(pid, nil) == [nil]
  end

  test "kill as it finishes" do
    for _ <- 1..300 do
      pid = Thread.start(waiting(1), [])
      Thread.join(pid, 1)
      Thread.kill(pid)
    end

    assert left() == {[], []}
  end
end
