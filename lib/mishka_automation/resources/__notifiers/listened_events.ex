# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.ListenedEvents do
  @moduledoc """
  Keeps every node's set of the CMS events a site listens on (`MishkaAutomation.Triggers.Taps`):
  after a change that may add or drop one, the site's set is read once and broadcast
  (`MishkaAutomation.Triggers.Taps.sync/1`).

    * On `MishkaAutomation.Trigger`: a trigger made or deleted, or one whose `type`, `settings`,
      switch or `removed_at` changed. A fire, which moves only its times, changes nothing.
    * On `MishkaAutomation.Workflow`: a workflow deleted, made live, or one whose `state` changed
      (published, paused, archived, restored).
    * On `MishkaAutomation.KnowledgeMemory`: a memory of a linked system made or deleted, or one
      whose `system` changed (`MishkaAutomation.Knowledge.Follow`).

  It is an Ash notifier, so it runs after the outermost transaction commits, in the process that
  made the change, and never for a change that was rolled back.
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias MishkaAutomation.Triggers.Taps

  @watched %{
    MishkaAutomation.Trigger => [:type, :settings, :on, :removed_at],
    MishkaAutomation.Workflow => [:state],
    MishkaAutomation.KnowledgeMemory => [:system]
  }

  @impl true
  def notify(%Notification{resource: resource, data: %{site_id: site_id}} = notification)
      when is_binary(site_id) and is_map_key(@watched, resource) do
    if moves?(notification, @watched[resource]), do: Taps.sync(site_id)
    :ok
  end

  def notify(_notification), do: :ok

  defp moves?(
         %Notification{resource: MishkaAutomation.KnowledgeMemory, action: %{type: type}} = memory,
         _watched
       )
       when type in [:create, :destroy],
       do: memory.data.system != "built_in"

  defp moves?(%Notification{action: %{type: :destroy}}, _watched), do: true

  defp moves?(
         %Notification{resource: MishkaAutomation.Workflow, action: %{type: :create}} = made,
         _watched
       ),
       do: made.data.state == :active

  defp moves?(%Notification{action: %{type: :create}}, _watched), do: true

  defp moves?(%Notification{changeset: %Ash.Changeset{} = changeset}, watched),
    do: Enum.any?(watched, &Ash.Changeset.changing_attribute?(changeset, &1))

  defp moves?(_notification, _watched), do: false
end
