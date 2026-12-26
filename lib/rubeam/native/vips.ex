defmodule RuBEAM.Native.Vips do
  @moduledoc """
  libvips' command-line tools (`vips`, `vipsheader`), for shims/vips.rb. The
  ruby-vips gem calls the library through FFI, inside the process; a tool is a
  process of its own, so an image that crashes libvips doesn't take the VM with it.
  """

  @doc "[exit status, output] of a tool, run without a shell; nil when it isn't installed"
  def run(tool, args, untrusted_blocked?) when tool in ["vips", "vipsheader"] do
    if exe = System.find_executable(tool) do
      env = if untrusted_blocked?, do: [{"VIPS_BLOCK_UNTRUSTED", "1"}], else: []
      {out, status} = System.cmd(exe, args, env: env, stderr_to_stdout: true)
      [status, out]
    end
  end
end
