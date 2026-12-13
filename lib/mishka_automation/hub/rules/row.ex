# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.Row do
  @moduledoc """
  The rules kept on one MCP (`MishkaAutomation.HubMcp`) or one key or sign-in
  (`MishkaAutomation.HubClient`), as the Rules tab of their pages changes them (#193, stage 8):
  read as the person on the page (in their site, or on All sites for a master), then saved
  through the row's own update, so its policies, its `MishkaAutomation.Resources.Changes.HubRowRules`
  (the shape, the ids, telemetry and the site's topic) and its announcement hold as for any edit.

  An MCP is saved with `:edit` (`:master_edit` for a master on All sites); a key with
  `:change_scope`, which keeps why on the key (`scope_why`). Adding a rule never loosens, so it
  says why itself; taking one away needs the person's reason.

      Rules.Row.add(admin, {:mcp, mcp.id}, [%{"tool" => "runs.start", "cap" => "never"}])
      #=> {:ok, %MishkaAutomation.HubMcp{rules: [%{"id" => _, "tool" => "runs.start", ...}]}}
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{HubClient, HubMcp}

  @type row :: {:mcp | :key, String.t()}

  @doc "Adds the rule maps `maps` to the row's rules, as `actor`: `{:ok, row}` or `{:error, error}`."
  @spec add(map(), row(), [map()]) :: {:ok, struct()} | {:error, term()}
  def add(actor, row, maps) when is_list(maps),
    do: changed(actor, row, &(&1 ++ maps), gettext("A rule was added on its Rules tab."))

  @doc """
  Takes the rule `id` away from the row's rules, as `actor`, with `why` (required: taking a rule
  away gives agents more freedom): `{:ok, row}` or `{:error, error}`.
  """
  @spec remove(map(), row(), String.t(), String.t() | nil) :: {:ok, struct()} | {:error, term()}
  def remove(actor, row, id, why) when is_binary(id) do
    case is_binary(why) and String.trim(why) != "" do
      true -> changed(actor, row, &Enum.reject(&1, fn kept -> kept["id"] == id end), why)
      false -> {:error, :why}
    end
  end

  defp changed(actor, row, fun, why) do
    with {:ok, record} <- read(actor, row) do
      save(record, actor, fun.(record.rules || []), why)
    end
  end

  defp read(%{site_id: nil} = actor, {:mcp, id}),
    do: Ash.get(HubMcp, id, action: :master_get, actor: actor)

  defp read(actor, {:mcp, id}), do: Ash.get(HubMcp, id, actor: actor, tenant: actor.site_id)

  defp read(%{site_id: nil} = actor, {:key, id}),
    do: Ash.get(HubClient, id, action: :master_get, actor: actor)

  defp read(actor, {:key, id}), do: Ash.get(HubClient, id, actor: actor, tenant: actor.site_id)

  defp save(%HubMcp{} = mcp, %{site_id: nil} = actor, rules, _why) do
    row = %{mcp | __metadata__: Map.delete(mcp.__metadata__, :tenant)}

    row
    |> Ash.Changeset.for_update(:master_edit, %{rules: rules}, actor: actor)
    |> Ash.update()
  end

  defp save(%HubMcp{} = mcp, actor, rules, _why) do
    mcp
    |> Ash.Changeset.for_update(:edit, %{rules: rules}, actor: actor, tenant: mcp.site_id)
    |> Ash.update()
  end

  defp save(%HubClient{} = client, actor, rules, why) do
    client
    |> Ash.Changeset.for_update(:change_scope, %{rules: rules, why: String.slice(why, 0, 300)},
      actor: actor,
      tenant: client.site_id
    )
    |> Ash.update()
  end
end
