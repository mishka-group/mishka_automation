# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubStart do
  @moduledoc """
  A run an agent starts through the MCP hub (`runs.start`, `workflows.dry_run`,
  `MishkaAutomation.Hooks.HubTools`, and the derived `automation:run:start` and
  `automation:run:start_from` of `MishkaAutomation.Hooks.AgentActions`) says so: it is started by
  a bot (`started_by_kind: :bot`) named after the agent's client
  (`context.shared.hub.client_name`), still as the person the agent acts for (`started_by`).

  It is on every action that starts a run by hand, the master twins too (`Run :start`,
  `:master_start`, `:start_from`, `:master_start_from`), since the hub runs a master's call
  through the twin (ADR 0027).

  A start that comes from a run (`context.shared.automation_origin`: `MishkaAutomation.Hub.Caller`'s
  `origin`, a step type's own `MishkaAutomation.Engine.Origin.opts/2`, `origin:` of
  `MishkaAutomation.API.start_run/5`), through the hub or not, holds to the loop guard of triggers
  (`MishkaAutomation.Engine.Origin`): it cannot start its own workflow again, nor a run deeper
  than the site's `runs.event_depth`; each refusal is told once (`Origin.stopped/1`) and is an
  error on `workflow_id`. A run it may start keeps its place in the chain (`signal_depth`).

  A start with neither, by hand or by a trigger, is left as it is.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Origin

  @impl true
  def change(changeset, _opts, _context) do
    case changeset.context do
      %{shared: %{hub: %{} = hub} = shared} ->
        changeset
        |> Changeset.force_change_attributes(%{
          started_by_kind: :bot,
          started_by_label: label(hub[:client_name])
        })
        |> chained(Origin.from(shared[:automation_origin]), "hub")

      %{shared: %{automation_origin: origin}} ->
        chained(changeset, Origin.from(origin), "start")

      _by_hand ->
        changeset
    end
  end

  defp label(name) when is_binary(name) and name != "", do: String.slice(name, 0, 120)
  defp label(_name), do: gettext("Agent")

  defp chained(changeset, nil, _event), do: changeset

  defp chained(changeset, origin, event) do
    workflow_id = Changeset.get_attribute(changeset, :workflow_id)
    site_id = site_of(changeset)
    limit = Origin.limit(site_id)

    cond do
      Origin.own?(origin, workflow_id) ->
        refused(changeset, origin, workflow_id, limit, {event, :same_workflow})

      Origin.too_deep(origin, limit) != :ok ->
        refused(changeset, origin, workflow_id, limit, {event, :too_deep})

      true ->
        Changeset.force_change_attribute(changeset, :signal_depth, Origin.next_depth(origin))
    end
  end

  defp refused(changeset, origin, workflow_id, limit, {event, reason}) do
    Origin.stopped(%{
      site_id: site_of(changeset),
      event: event,
      workflow_id: workflow_id,
      origin: origin,
      depth: Origin.next_depth(origin),
      limit: limit,
      reason: reason
    })

    Changeset.add_error(changeset, field: :workflow_id, message: note(reason))
  end

  # A master's twin names the site in its `site_id`.
  defp site_of(changeset), do: changeset.tenant || Changeset.get_attribute(changeset, :site_id)

  defp note(:same_workflow), do: gettext("A run of this workflow cannot start it again.")
  defp note(:too_deep), do: Origin.too_deep_note()
end
