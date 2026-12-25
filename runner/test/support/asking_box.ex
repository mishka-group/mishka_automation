# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.AskingBox do
  @moduledoc "The open box, whose every program with a door asks there for a name that is not listed."

  @behaviour MishkaRunner.Box

  alias MishkaRunner.Test.OpenBox

  @impl true
  def key, do: "asking"

  @impl true
  def wrap(command, %{door: nil} = place), do: OpenBox.wrap(command, place)

  def wrap(command, %{door: folder} = place) do
    "HTTP/1.1 403 Forbidden\r\n" <> _why = ask(folder, "not-listed.test")
    OpenBox.wrap(command, place)
  end

  @doc "What the door in `folder` answers a program that wants a tunnel to `host`."
  def ask(folder, host) do
    {:ok, door} = :gen_tcp.connect({:local, Path.join(folder, "s")}, 0, [:binary, active: false])
    :ok = :gen_tcp.send(door, "CONNECT #{host}:443 HTTP/1.1\r\nHost: #{host}:443\r\n\r\n")
    {:ok, said} = :gen_tcp.recv(door, 0)
    :gen_tcp.close(door)
    said
  end

  @impl true
  defdelegate ready?, to: OpenBox

  @impl true
  defdelegate reach, to: OpenBox

  @impl true
  defdelegate versions(programs), to: OpenBox

  @impl true
  defdelegate inside(folders), to: OpenBox

  @impl true
  defdelegate clear(owner, work), to: OpenBox
end
