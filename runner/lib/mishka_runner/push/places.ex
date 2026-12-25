# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Push.Places do
  @moduledoc """
  The repositories this machine may push to: what its owner names in this program's environment, and nothing
  the site can change. Without it the machine pushes nowhere.

      MISHKA_RUNNER_PUSHES_TO="https://github.com/acme/shop https://github.com/acme/site"

  Each is the whole `https://` address of one repository, with a space or a comma between them. There are no
  patterns. Large and small letters are the same, as they are for the code hosts, and an ending `.git` does
  not count.
  """

  @setting "MISHKA_RUNNER_PUSHES_TO"
  @address ~r"\Ahttps://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:\d+)?(/(?!\.+(/|\z))[\w.~-]+){2,}\z"i

  @doc "The addresses its owner names, and what is there but is none."
  @spec read() :: {[String.t()], [String.t()]}
  def read do
    @setting
    |> System.get_env("")
    |> String.split(~r/[\s,]+/, trim: true)
    |> Enum.map(&plain/1)
    |> Enum.uniq_by(&String.downcase/1)
    |> Enum.split_with(&(&1 =~ @address))
  end

  @doc "The address of `repository` as its owner wrote it, or `:error` when it is not named."
  @spec find(String.t()) :: {:ok, String.t()} | :error
  def find(repository) do
    {places, _wrong} = read()
    asked = repository |> plain() |> String.downcase()

    case Enum.find(places, &(String.downcase(&1) == asked)) do
      nil -> :error
      place -> {:ok, place}
    end
  end

  defp plain(address),
    do: address |> String.trim_trailing("/") |> String.replace_suffix(".git", "")
end
