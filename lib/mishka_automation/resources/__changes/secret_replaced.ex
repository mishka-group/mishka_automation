# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SecretReplaced do
  @moduledoc """
  A webhook trigger's `:new_secret`: drops the sealed secret, so
  `MishkaAutomation.Resources.Changes.BuildTrigger` (which runs next) makes a new one and hands it
  back once in the record's `:secret` metadata. In the same transaction it keeps the line of the
  activity log (`MishkaAutomation.TriggerChange`) and tells an open log of the site
  (`MishkaCmsCore.Activity.Behaviours.UnionSource.changed/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_trigger, :secret_replaced]` once the new secret is kept, with the
      measurement `count: 1` and the metadata `:site_id`, `:trigger_id`, `:workflow_id` and
      `:by_id`.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, context) do
    by_id = context.actor && Map.get(context.actor, :id)

    changeset
    |> Changeset.force_change_attribute(:secret, nil)
    |> Changeset.after_action(fn _changeset, trigger -> recorded(trigger, by_id) end)
  end

  defp recorded(trigger, by_id) do
    line = %{
      trigger_id: trigger.id,
      workflow_id: trigger.workflow_id,
      title: trigger.title,
      kind: :secret_replaced,
      by_id: by_id
    }

    with {:ok, _line} <-
           MishkaAutomation.TriggerChange
           |> Changeset.for_create(:record, line, tenant: trigger.site_id, authorize?: false)
           |> Ash.create() do
      :telemetry.execute(
        [:mishka_cms, :automation_trigger, :secret_replaced],
        %{count: 1},
        Map.merge(Map.take(line, [:trigger_id, :workflow_id, :by_id]), %{site_id: trigger.site_id})
      )

      MishkaCmsCore.Activity.Behaviours.UnionSource.changed(trigger.site_id)
      {:ok, trigger}
    end
  end
end
