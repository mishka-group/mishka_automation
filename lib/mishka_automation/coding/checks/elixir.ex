# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Elixir do
  @moduledoc "What the five checks of an Elixir repository share: Hex, Rebar and the packages, fetched once."

  @doc "The lines that run before them."
  @spec setup() :: [String.t()]
  def setup do
    ["mix local.hex --force --if-missing && mix local.rebar --force --if-missing", "mix deps.get"]
  end

  @doc "Whether `file` holds Elixir."
  @spec code?(String.t()) :: boolean()
  def code?(file), do: Path.extname(file) in ~w(.ex .exs)
end
