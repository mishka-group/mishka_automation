# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ElixirScript.Plugin do
  @moduledoc """
  Offers Elixir (`MishkaAutomation.ElixirScript`) on `"automation:script_languages"`, the way an
  extension adds a script language: it answers the kind's modules with Elixir after them.
  Registered in `MishkaAutomation.Application`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:script_languages", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.ElixirScript]}}

  def call(data), do: {:reply, data}
end
