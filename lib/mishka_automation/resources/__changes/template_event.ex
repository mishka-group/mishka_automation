# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TemplateEvent do
  @moduledoc """
  Announces what happened to a saved template (`MishkaAutomation.SavedTemplate`) once its action
  has succeeded: `change {TemplateEvent, event: :saved}` emits the telemetry event
  `MishkaAutomation.Template.event/1` names, with the measurement `:count` (`1`) and the metadata
  `:id`, `:site_id` (nil for a template of every site) and `:action` (the action's name).
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, opts, _context) do
    event = MishkaAutomation.Template.event(Keyword.fetch!(opts, :event))
    Changeset.after_action(changeset, &announce(&1, &2, event))
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}

  defp announce(changeset, row, event) do
    :telemetry.execute(event, %{count: 1}, %{
      id: row.id,
      site_id: row.site_id,
      action: changeset.action.name
    })

    {:ok, row}
  end
end
