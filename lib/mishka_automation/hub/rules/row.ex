# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.Row do
  @moduledoc """
  The rules kept on one MCP (`MishkaAutomation.HubMcp`) or one key or sign-in
  (`MishkaAutomation.HubClient`), as the Rules tab of their pages changes them (#193): rows of
  `MishkaAutomation.HubRule` with the MCP's or the key's id, kept in memory with the site's
  (`MishkaAutomation.Hub.Rules.Kept.of_row/1`).

  The row is read first as the person on the page (in their site, or by id for a master), so its
  read policy decides who reaches it; then the change goes through
  `MishkaAutomation.ToolChange :rule` on the row's site, exactly as a rule of the site does: the
  hub's manage area, one line of the activity log with why, the same checks of the rule
  (`MishkaAutomation.Resources.Changes.HubRuleChanged`), soft removal with Restore, and the
  site's topic told after the commit.

      Rules.Row.add(admin, {:mcp, mcp.id}, [%{tool: "runs.start", cap: :never}])
      #=> {:ok, [%MishkaAutomation.Hub.Rule{source: :mcp, tool: "runs.start", cap: :never}]}
  """

  alias MishkaAutomation.{HubClient, HubMcp, ToolChange}

  @type row :: {:mcp | :key, String.t()}

  @doc """
  Adds the rule maps `maps` (`MishkaAutomation.Hub.Rule`'s fields) to the row, as `actor`, one
  line each: `{:ok, rules}` or the first `{:error, error}`.
  """
  @spec add(map(), row(), [map()]) :: {:ok, [MishkaAutomation.Hub.Rule.t()]} | {:error, term()}
  def add(actor, row, maps) when is_list(maps) do
    Enum.reduce_while(maps, {:ok, []}, fn map, {:ok, rules} ->
      case run(actor, row, %{kind: :rule_added, rule: map}) do
        {:ok, line} -> {:cont, {:ok, rules ++ line.__metadata__.rules}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  @doc """
  Runs one `MishkaAutomation.ToolChange :rule` on the row's own rules as `actor`: `input` holds
  its `kind` and the arguments of that kind (`rule`, or `tools`, `every`, `cap` and `line`;
  `rule_id`; `reason`). `{:ok, line}` (its rules in `line.__metadata__.rules`) or
  `{:error, error}`; a row `actor` may not read is `{:error, :not_found}`.
  """
  @spec run(map(), row(), map()) :: {:ok, struct()} | {:error, term()}
  def run(actor, {kind, id} = row, input) when kind in [:mcp, :key] and is_map(input) do
    with {:ok, record} <- read(actor, row) do
      ToolChange
      |> Ash.Changeset.for_create(:rule, Map.put(input, owner(kind), id),
        actor: actor,
        tenant: record.site_id
      )
      |> Ash.create()
    end
  end

  @doc """
  Takes the rule `id` away from the row's rules, as `actor`, with `why` (required: taking a rule
  away gives agents more freedom): `:ok` or `{:error, error}`. It is archived, so Restore brings
  it back.
  """
  @spec remove(map(), row(), String.t(), String.t() | nil) :: :ok | {:error, term()}
  def remove(actor, row, id, why) when is_binary(id),
    do: actor |> run(row, %{kind: :rule_removed, rule_id: id, reason: why}) |> done()

  @doc "Puts the rule `id` taken away from the row back, as `actor`: `:ok` or `{:error, error}`."
  @spec restore(map(), row(), String.t()) :: :ok | {:error, term()}
  def restore(actor, row, id) when is_binary(id),
    do: actor |> run(row, %{kind: :rule_restored, rule_id: id}) |> done()

  @doc "Deletes the archived rule `id` of the row for good, as `actor`: `:ok` or `{:error, error}`."
  @spec permanent_destroy(map(), row(), String.t()) :: :ok | {:error, term()}
  def permanent_destroy(actor, row, id) when is_binary(id),
    do: actor |> run(row, %{kind: :rule_deleted, rule_id: id}) |> done()

  defp done({:ok, _line}), do: :ok
  defp done(error), do: error

  defp owner(:mcp), do: :mcp_id
  defp owner(:key), do: :client_id

  defp read(%{site_id: nil} = actor, {:mcp, id}),
    do: Ash.get(HubMcp, id, action: :master_get, actor: actor)

  defp read(actor, {:mcp, id}), do: Ash.get(HubMcp, id, actor: actor, tenant: actor.site_id)

  defp read(%{site_id: nil} = actor, {:key, id}),
    do: Ash.get(HubClient, id, action: :master_get, actor: actor)

  defp read(actor, {:key, id}), do: Ash.get(HubClient, id, actor: actor, tenant: actor.site_id)
end
