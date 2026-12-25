# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ServerToolsChanged do
  @moduledoc """
  An outside server was added, or lists other tools than before: once that is committed a workflow that waited
  for one of them goes on (`MishkaAutomation.Engine.Needs.changed/0`), and the eval suites whose work may call
  one are asked (`MishkaAutomation.Evals.AfterChange`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Evals.AfterChange
  alias MishkaAutomation.Hub.Servers

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(fn _changeset, server ->
      :ok = Needs.changed()
      {:ok, server}
    end)
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, server} = done ->
        start = Servers.tools_start(server.prefix)
        :ok = AfterChange.tool(server.site_id, &String.starts_with?(&1, start))
        done

      _changeset, not_done ->
        not_done
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
