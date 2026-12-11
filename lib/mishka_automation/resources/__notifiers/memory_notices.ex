# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.MemoryNotices do
  @moduledoc """
  Tells every node to forget what it keeps of a workflow's triggers
  (`MishkaAutomation.Memory.Triggers.forget/1`) when a change may make it wrong (#142):

    * on `MishkaAutomation.Trigger`: one made or deleted, or one whose `type`, `settings`, switch,
      `dedupe`, secret or `removed_at` changed; a fire, which moves only its times, tells nothing;
    * on `MishkaAutomation.Workflow`: one deleted, or one whose `state`, `level`, `live_mode`,
      live version or `memory_at_once` changed (a publish, a pause, a level, a cap).

  A workflow deleted, archived or moved to durable runs also has every node retire the plan it
  keeps (`MishkaAutomation.Memory.Plan.retire/1`), so it is erased a minute later.

  An Ash notifier: it runs after the outermost transaction commits, never for a change that was
  rolled back.
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias MishkaAutomation.Memory.Triggers

  @watched %{
    MishkaAutomation.Trigger => [:type, :settings, :on, :dedupe, :secret, :removed_at],
    MishkaAutomation.Workflow => [:state, :level, :live_mode, :live_version_id, :memory_at_once]
  }

  @impl true
  def notify(%Notification{resource: resource} = notification)
      when is_map_key(@watched, resource) do
    if moves?(notification, @watched[resource]), do: Triggers.forget(workflow_id(notification))
    if retires?(notification), do: Triggers.retire(notification.data.id)
    :ok
  end

  def notify(_notification), do: :ok

  defp workflow_id(%Notification{resource: MishkaAutomation.Workflow, data: data}), do: data.id
  defp workflow_id(%Notification{data: data}), do: data.workflow_id

  defp retires?(%Notification{resource: MishkaAutomation.Workflow, action: %{type: :destroy}}),
    do: true

  defp retires?(%Notification{resource: MishkaAutomation.Workflow, data: data}),
    do: data.state == :archived or data.live_mode != :memory

  defp retires?(_notification), do: false

  defp moves?(%Notification{action: %{type: type}}, _watched) when type in [:create, :destroy],
    do: true

  defp moves?(%Notification{changeset: %Ash.Changeset{} = changeset}, watched),
    do: Enum.any?(watched, &Ash.Changeset.changing_attribute?(changeset, &1))

  defp moves?(_notification, _watched), do: false
end
