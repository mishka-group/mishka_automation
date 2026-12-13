# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubRowRules do
  @moduledoc """
  The `rules` of an MCP (`MishkaAutomation.HubMcp`) or a key (`MishkaAutomation.HubClient`)
  (#193, ADR 0023): each map must build as a `MishkaAutomation.Hub.Rule` that caps (`:alone` is
  no rule), and is kept in the rule's stored form with an id of its own, so a page can take one
  away. Hand it `source: :mcp` or `source: :key`.

  After the commit it tells the site's open pages (`MishkaAutomation.Hub.Rules.told/2`) and
  emits `[:mishka_cms, :automation_hub, :rule, :changed]` once for each rule added or taken away,
  with `scope: :mcp` or `:key`. Who, when and why stay on the row's own announcement and, for a
  key, its `scope_why`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Hub.{Rule, Rules}
  alias MishkaAutomation.Resources.Changes.HubRuleChanged

  @impl true
  def init(opts) do
    case opts[:source] do
      source when source in [:mcp, :key] -> {:ok, opts}
      _other -> {:error, "source must be :mcp or :key"}
    end
  end

  @impl true
  def change(changeset, opts, context) do
    case Changeset.changing_attribute?(changeset, :rules) do
      true -> kept(changeset, opts[:source], context.actor)
      false -> changeset
    end
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}

  defp kept(changeset, source, actor) do
    before = (changeset.data && Map.get(changeset.data, :rules)) || []
    maps = Changeset.get_attribute(changeset, :rules) || []

    case built(maps, source) do
      {:ok, rules} ->
        stored = Enum.map(rules, &Rule.kept/1)

        changeset
        |> Changeset.force_change_attribute(:rules, stored)
        |> Changeset.after_transaction(&told(&1, &2, source, actor, {before, stored}))

      :error ->
        Changeset.add_error(changeset,
          field: :rules,
          message: gettext("Each rule names a tool, a prefix or every tool, and what it does.")
        )
    end
  end

  defp built(maps, source) do
    Enum.reduce_while(maps, {:ok, []}, fn map, {:ok, rules} ->
      map = if is_map(map), do: Map.put_new(map, "id", Ecto.UUID.generate()), else: map

      case Rules.built(id_once(map), source) do
        {:ok, rule} -> {:cont, {:ok, rules ++ [rule]}}
        {:error, _reason} -> {:halt, :error}
      end
    end)
  end

  # A map with an atom `:id` keeps it; one with neither key got a fresh "id" above.
  defp id_once(%{id: _id} = map), do: Map.delete(map, "id")
  defp id_once(map), do: map

  defp told(changeset, {:ok, row}, source, actor, {before, stored}) do
    site_id = changeset.to_tenant || Map.get(row, :site_id)
    # Both lists are in the stored form: string keys, as the row reads them back.
    ids = fn rules -> MapSet.new(rules, & &1["id"]) end
    {was, now} = {ids.(before), ids.(stored)}

    for {rules, kind, keep} <- [{stored, :rule_added, was}, {before, :rule_removed, now}],
        rule <- rules,
        not MapSet.member?(keep, rule["id"]) do
      :telemetry.execute(HubRuleChanged.changed_event(), %{count: 1}, %{
        site_id: site_id,
        scope: source,
        kind: kind,
        cap: cap(rule),
        actor_id: actor && Map.get(actor, :id)
      })
    end

    if was != now or before != stored, do: Rules.told(site_id, source)
    {:ok, row}
  end

  defp told(_changeset, error, _source, _actor, _rules), do: error

  defp cap(rule) do
    case Rules.built(rule, :mcp) do
      {:ok, %Rule{cap: cap}} -> cap
      _none -> nil
    end
  end
end
