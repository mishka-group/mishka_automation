# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Program do
  @moduledoc """
  Starts a program of a stranger with `priv/launch.sh`: in a process group of its own, which ends with
  the port, with an input that is a file, and with only the environment it is given by name.

  The port sends the lines it prints (`{port, {:data, {:eol, line}}}`) and then its exit code
  (`{port, {:exit_status, code}}`), after everything it started has let go of its output.
  """

  alias MishkaRunner.Home

  @environment ~w(PATH HOME USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TMPDIR TERM) ++
                 ~w(DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG XDG_RUNTIME_DIR)

  @typedoc """
  `folder` holds its `input` and what it complains about, `at` is where it starts, `grace` the seconds
  between TERM and KILL, `keeps` the names of our own environment it gets besides the usual ones, and
  `env` what it gets on top.
  """
  @type how :: %{
          folder: String.t(),
          at: String.t(),
          grace: non_neg_integer(),
          input: iodata(),
          keeps: [String.t()],
          env: [{String.t(), String.t()}]
        }

  @doc "Starts `program` with `args`."
  @spec open(MishkaRunner.Box.command(), how()) :: port()
  def open({program, args}, how) do
    Home.write_text!(Path.join(how.folder, "input"), how.input)

    Port.open({:spawn_executable, "/bin/sh"}, [
      :binary,
      :exit_status,
      :hide,
      {:line, 65_536},
      cd: how.at,
      env: environment(how),
      args: [launcher(), "#{how.grace}", how.folder, program | args]
    ])
  end

  @doc "Ends it and all it started: TERM, then KILL. Its exit code still comes."
  @spec stop(port()) :: true
  def stop(port), do: Port.command(port, "stop\n")

  @doc "The last line it complained with, or nothing."
  @spec last_error(String.t()) :: String.t() | nil
  def last_error(folder) do
    case File.read(Path.join(folder, "errors")) do
      {:ok, said} -> last_line(said)
      _none -> nil
    end
  end

  @doc "The last line of `text` that says something, or nothing. Git's hints say how to use git."
  @spec last_line(String.t()) :: String.t() | nil
  def last_line(text) do
    line =
      text
      |> clean()
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "hint:")))
      |> List.last()

    line && String.slice(line, 0, 300)
  end

  @doc "`text` without the colours and moves of a terminal, and without what is no text."
  @spec clean(String.t()) :: String.t()
  def clean(text) do
    text
    |> String.replace_invalid()
    |> String.replace(~r/\e\[[0-9;?]*[ -\/]*[@-~]|\e\][^\a\e]*(\a|\e\\)/, "")
    |> String.replace(~r/[^\P{C}\n\t]/u, "")
  end

  defp launcher, do: Application.app_dir(:mishka_runner, "priv/launch.sh")

  # Our own environment may hold a key, so what is not named is taken away.
  defp environment(how) do
    allowed = @environment ++ how.keeps
    dropped = for {name, _value} <- System.get_env(), name not in allowed, do: {name, false}
    given = for {name, value} <- how.env, do: {name, String.to_charlist(value)}

    for {name, value} <- dropped ++ given, do: {String.to_charlist(name), value}
  end
end
