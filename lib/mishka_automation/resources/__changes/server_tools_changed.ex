# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ServerToolsChanged do
  @moduledoc """
  An outside server was added, or lists other tools than before: once that is committed a workflow that waited
  for one of them goes on (`MishkaAutomation.Engine.Needs.changed/0`), the waiting cards that ask about one
  say its words of now (`MishkaAutomation.Hub.AskedCard.tools_changed/1`), and the eval suites whose work may
  call one are asked (`MishkaAutomation.Evals.AfterChange`).

  A read puts the tools on the row as it is written, so whether they are others is asked of the row it wrote.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Evals.AfterChange
  alias MishkaAutomation.Hub.{AskedCard, Servers}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(fn changeset, server ->
      if others?(changeset, server), do: :ok = Needs.changed()
      {:ok, server}
    end)
    |> Ash.Changeset.after_transaction(fn
      changeset, {:ok, server} = done ->
        if others?(changeset, server), do: :ok = asked(server)
        done

      _changeset, not_done ->
        not_done
    end)
  end

  defp others?(%{data: data}, server), do: (Map.get(data, :tools) || []) != server.tools

  defp asked(server) do
    :ok = AskedCard.tools_changed(server)
    start = Servers.tools_start(server.prefix)
    AfterChange.tool(server.site_id, &String.starts_with?(&1, start))
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
