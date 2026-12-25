# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MayAnswer do
  @moduledoc """
  Holds a trigger that answers a CMS event (`MishkaAutomation.Triggers.Answering`) to what its
  workflow may do, as it is added, edited, switched on or brought back on the Triggers tab, and a
  paused workflow with one as it is resumed: the live version runs in memory and only reads on its
  way to an answer, and no other live workflow of the site answers the same event. Each finding is
  an error, on the trigger's `event` or the workflow's `state`.

  The builder's own triggers are held to it by the publish that brings them
  (`MishkaAutomation.Resources.Changes.Publish`). A workflow with no live version is held to it as it
  is published. It reads nothing for any other trigger.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.{Trigger, Version, Workflow}
  alias MishkaAutomation.Triggers.Answering
  alias MishkaAutomation.Workflow.Definition

  @impl true
  def change(%{resource: Trigger} = changeset, _opts, context) do
    settings = Changeset.get_attribute(changeset, :settings)

    case {settings, Changeset.get_attribute(changeset, :on)} do
      {%{"delivery" => "answer"}, on} when on != false ->
        Changeset.before_action(changeset, &trigger(&1, settings, context.actor))

      _background ->
        changeset
    end
  end

  def change(%{resource: Workflow} = changeset, _opts, context),
    do: Changeset.before_action(changeset, &workflow(&1, context.actor))

  defp trigger(changeset, settings, actor) do
    workflow_id = Changeset.get_attribute(changeset, :workflow_id)

    workflow =
      Ash.get!(Workflow, workflow_id,
        load: [:live_version],
        tenant: site(changeset),
        authorize?: false
      )

    triggers = Answering.triggers(site(changeset), workflow_id)

    changeset
    |> refused(held(workflow, settings), :event)
    |> refused(twice(workflow, [settings["event"]], triggers, actor), :event)
  end

  defp workflow(changeset, actor) do
    workflow_id = changeset.data.id
    triggers = Answering.triggers(site(changeset), workflow_id)
    own = for %{workflow_id: ^workflow_id} = trigger <- triggers, do: trigger.settings["event"]
    refused(changeset, Answering.twice(own, triggers, workflow_id, actor), :state)
  end

  defp twice(%{state: :active, id: id}, events, triggers, actor),
    do: Answering.twice(events, triggers, id, actor)

  defp twice(_not_live, _events, _triggers, _actor), do: []

  defp held(%{live_version: %Version{definition: stored}} = workflow, settings) do
    case Definition.builder(stored) do
      {:ok, definition} ->
        definition |> Answering.findings(workflow.site_id, [settings]) |> Answering.refusals()

      {:error, _broken} ->
        []
    end
  end

  defp held(_never_published, _settings), do: []

  defp site(changeset),
    do: changeset.tenant || Changeset.get_attribute(changeset, :site_id)

  defp refused(changeset, findings, field),
    do:
      Enum.reduce(findings, changeset, fn finding, changeset ->
        Changeset.add_error(changeset, field: field, message: finding.message)
      end)
end
