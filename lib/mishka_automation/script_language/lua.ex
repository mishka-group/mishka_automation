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

  @impl true
  defdelegate refused_calls(code), to: Expression

  @impl true
  defdelegate unknown_names(code, known), to: Expression
end
