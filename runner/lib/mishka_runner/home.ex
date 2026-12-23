# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Home do
  @moduledoc """
  The folder this program keeps its files in: `~/.mishka-runner`, or `MISHKA_RUNNER_HOME`. Only its
  user reads it (`0700`, every file `0600`), and a file others could read is refused
  (`{:error, :open_to_others}`), as `ssh` does with a key.

  | Path | What it holds |
  |---|---|
  | `pairing` | the site and the machine's key (`MishkaRunner.Pairing`) |
  | `numbers` | the numbers of the work it was given, so none is started twice |
  | `status` | when the site last answered, for `status` |
  | `tasks/<task>/` | what one task needs (`MishkaRunner.Session`) |
  """

  import Bitwise

  @doc "Where it is."
  @spec path() :: String.t()
  def path do
    System.get_env("MISHKA_RUNNER_HOME") || Path.join(System.user_home!(), ".mishka-runner")
  end

  @doc "Makes the folder `path` with every folder above it, for its user alone."
  @spec folder!(String.t()) :: String.t()
  def folder!(path) do
    File.mkdir_p!(path)
    File.chmod!(path, 0o700)
    path
  end

  @doc """
  Writes `data` as JSON to `path`. The file is its user's alone before anything is in it, and takes
  the old one's place at once, so a program that dies while it writes leaves the old one.
  """
  @spec write!(String.t(), term()) :: :ok
  def write!(path, data), do: write_text!(path, JSON.encode!(data))

  @doc "Writes `text` to `path` as `write!/2` does."
  @spec write_text!(String.t(), iodata()) :: :ok
  def write_text!(path, text) do
    path |> Path.dirname() |> folder!()
    new = "#{path}.new"
    File.rm(new)
    File.touch!(new)
    File.chmod!(new, 0o600)
    File.write!(new, text, [:sync])
    File.rename!(new, path)
  end

  @doc "What `write!/2` kept at `path`; `:none` when there is no such file, or nothing readable in it."
  @spec read(String.t()) :: {:ok, term()} | :none | {:error, :open_to_others}
  def read(path) do
    with {:ok, %{mode: mode}} <- File.stat(path),
         {:mode, 0} <- {:mode, mode &&& 0o077},
         {:ok, data} <- path |> File.read!() |> JSON.decode() do
      {:ok, data}
    else
      {:mode, _others} -> {:error, :open_to_others}
      _missing_or_broken -> :none
    end
  end
end
