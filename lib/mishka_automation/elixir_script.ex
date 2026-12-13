# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ElixirScript do
  @moduledoc """
  Elixir as a script language (#128): a condition, a loop and a Done when may be written in
  Elixir, which runs through `MishkaAutomation.ElixirScript.Interpreter`, a walk of its syntax tree
  that never compiles or evaluates it, calls only the functions of
  `MishkaAutomation.ElixirScript.Allowed` and stops at its limits.

      steps.fetch.output.status == 200 and length(input.items) > 0

  It reads the same names as Lua in each place (`MishkaAutomation.Script.Help`), at most 500
  characters, 1,000 steps of the walk, 250 ms and 8 MB. It is off on every site until a master
  names the site in `automation.scripts.elixir.sites`, and writing it needs
  `admin:dashboard:automation:script_elixir` (`MishkaAutomation.ScriptLanguages`).

  It is offered to Automation on `"automation:script_languages"` by its own plugin
  (`MishkaAutomation.ElixirScript.Plugin`), as an extension would, so it can leave for a package
  of its own. A script step in Elixir is not offered: it needs a node of its own (#128, stage 2).
  """

  use MishkaAutomation.ScriptLanguage,
    key: "elixir",
    label: "Elixir",
    summary:
      "Elixir read by an interpreter that runs only what it allows: no compile, no atom, a step limit.",
    editor: "elixir",
    isolation: :in_vm,
    permissions: ~w(admin:dashboard:automation:script_elixir admin:api:automation:script_elixir),
    on_by_default: false,
    longest: 500

  alias MishkaAutomation.ElixirScript.Interpreter

  @longest 500

  @impl true
  def check(code) when is_binary(code) and code != "" do
    cond do
      String.length(code) > @longest -> {:error, :too_long}
      Interpreter.parse(code) == :error -> {:error, :unreadable}
      true -> :ok
    end
  end

  def check(_code), do: {:error, :empty}

  @impl true
  def expression(code, globals, limits) do
    with :ok <- check(code),
         {:ok, answer} <- Interpreter.answer(code, globals, limits) do
      {:ok, answer === true}
    end
  end

  @impl true
  def refused_calls(code) do
    case Interpreter.parse(code) do
      {:ok, ast} -> {:ok, Interpreter.refused_calls(ast)}
      :error -> :error
    end
  end

  @impl true
  def unknown_names(code, known) do
    case Interpreter.parse(code) do
      {:ok, ast} -> {:ok, Interpreter.unknown_names(ast, known)}
      :error -> :error
    end
  end
end
