# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ScriptLanguage.Lua do
  @moduledoc """
  The core's script language (#94, #127): Lua on the `lua` package, a VM written in Elixir with
  its own sandbox on, so nothing native runs. An expression runs as
  `MishkaAutomation.Script.Expression` (a fresh VM, 1,000 instructions, 500 characters, nothing
  to call) and a script step's code as `MishkaAutomation.Script` (a task with a time, memory and
  depth limit, the Automation actions labelled `:script` to call). It is the one language a site
  may write without a master turning it on, under the permission `…:automation:script`.
  """

  use MishkaAutomation.ScriptLanguage,
    key: "lua",
    label: "Lua",
    summary:
      "Lua in a sandboxed VM written in Elixir: nothing native, killed by time and memory.",
    editor: "lua",
    isolation: :in_vm,
    permissions: ~w(admin:dashboard:automation:script admin:api:automation:script),
    on_by_default: true,
    longest: 500

  alias MishkaAutomation.Script
  alias MishkaAutomation.Script.Expression

  @impl true
  defdelegate check(code), to: Expression

  @impl true
  def expression(code, globals, _limits), do: Expression.run(code, globals)

  @impl true
  def run(code, ctx), do: Script.run(code, ctx)

  @keywords ~w(and break do else elseif end false for function goto if in local nil not or
               repeat return then true until while)

  @impl true
  def path(path) do
    [root | rest] = String.split(path, ".")
    Enum.reduce(rest, root, &(&2 <> part(&1)))
  end

  # Lua counts a list from 1, a path from 0; a name that is not a Lua name stands in brackets.
  defp part(name) do
    case {Integer.parse(name), Regex.match?(~r/^[A-Za-z_][A-Za-z0-9_]*$/, name)} do
      {{at, ""}, _name?} when at >= 0 -> "[#{at + 1}]"
      {_text, true} when name not in @keywords -> "." <> name
      _quoted -> "[" <> JSON.encode!(name) <> "]"
    end
  end

  @impl true
  defdelegate refused_calls(code), to: Expression

  @impl true
  defdelegate unknown_names(code, known), to: Expression
end
