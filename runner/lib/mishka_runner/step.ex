# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Step do
  @moduledoc """
  Runs one shell line in a box and waits for its end. The process that calls `run/2` owns it: when
  that process dies, the line and all it started end too.
  """

  alias MishkaRunner.{Box, Program}

  @most_lines 100
  @most_letters 500
  @most_bytes 50_000

  @typedoc """
  `folder` holds its input and errors, `seconds` is the time it has. `wrap` is the box's own, asked by the
  process that clears when this one is ended from outside.
  """
  @type step :: %{
          box: module(),
          wrap: (Box.command(), Box.place() -> Box.command()),
          place: Box.place(),
          folder: String.t(),
          grace: non_neg_integer(),
          seconds: integer(),
          input: iodata()
        }

  @type code :: non_neg_integer() | :time_is_up | :full
  @type result :: %{code: code(), lines: [String.t()]}

  @doc "Runs `line`. Answers its exit code and the last lines it printed: #{@most_lines}, and no more than the site takes."
  @spec run(String.t(), step()) :: result()
  def run(_line, %{seconds: seconds}) when seconds <= 0, do: %{code: :time_is_up, lines: []}

  def run(line, step) do
    port =
      {"sh", ["-c", line]}
      |> step.wrap.(step.place)
      |> Program.open(%{
        folder: step.folder,
        grace: step.grace,
        input: step.input,
        keeps: [],
        env: []
      })

    timer = Process.send_after(self(), {:time_is_up, port}, step.seconds * 1_000)
    result = wait(port, "", %{code: nil, lines: []})
    Process.cancel_timer(timer)
    code = code(result.code, step.folder)
    if code in [:time_is_up, :full], do: step.box.clear(step.place.owner, step.place.work)
    %{result | code: code, lines: last(result.lines)}
  end

  defp code(:time_is_up, _folder), do: :time_is_up

  defp code(code, folder), do: if(Program.full?(folder), do: :full, else: started(code, folder))

  # Docker answers 1 for a box it could not start, as a program that failed does.
  defp started(1, folder) do
    case Program.last_error(folder) do
      "Error response from daemon: " <> _why -> 125
      _its_own -> 1
    end
  end

  defp started(code, _folder), do: code

  # The newest line comes first in what was read, and last in what is told.
  defp last(lines) do
    lines
    |> Enum.map(&readable/1)
    |> Enum.reduce_while({[], @most_bytes}, fn line, {kept, left} ->
      case left - byte_size(JSON.encode!(line)) - 1 do
        left when left < 0 -> {:halt, {kept, left}}
        left -> {:cont, {[line | kept], left}}
      end
    end)
    |> elem(0)
  end

  defp wait(port, part, result) do
    receive do
      {^port, {:data, {:noeol, more}}} ->
        wait(port, joined(part, more), result)

      {^port, {:data, {:eol, more}}} ->
        lines = [joined(part, more) | Enum.take(result.lines, @most_lines - 1)]
        wait(port, "", %{result | lines: lines})

      {^port, {:exit_status, code}} ->
        %{result | code: result.code || code}

      {:time_is_up, ^port} ->
        Program.stop(port)
        wait(port, part, %{result | code: :time_is_up})
    end
  end

  # Only the beginning of a very long line is kept.
  defp joined(part, _more) when byte_size(part) > 4 * @most_letters, do: part
  defp joined(part, more), do: part <> more

  defp readable(line), do: line |> Program.clean() |> String.slice(0, @most_letters)
end
