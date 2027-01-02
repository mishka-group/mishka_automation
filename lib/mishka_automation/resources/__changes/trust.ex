# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Trust do
  @moduledoc """
  Turns the site's trust in a connection or a webhook (`MishkaAutomation.Guard.Trusted`) on or off:

    * `turn: :on` keeps who trusts it and when, `turn: :off` takes both away;
    * `turn: :kept` takes them away from a trigger that may not be trusted any more as it is now, was removed before, or is
      told to (`untrust`).

  A trigger's turn is a line of the activity log (`MishkaAutomation.TriggerChange`), a connection's one of its history
  (`MishkaAutomation.Resources.Changes.ConnectionHistory`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Guard.Trusted
  alias MishkaAutomation.{Trigger, TriggerChange}
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @impl true
  def change(changeset, [turn: :on], %{actor: actor} = context) do
    changeset
    |> Changeset.force_change_attributes(%{
      trusted_at: DateTime.utc_now(),
      trusted_by_id: id(actor)
    })
    |> told(context)
  end

  def change(changeset, [turn: :off], context), do: changeset |> off() |> told(context)

  def change(%{data: %{trusted_at: nil}} = changeset, [turn: :kept], _context), do: changeset

  def change(changeset, [turn: :kept], context) do
    Changeset.before_action(changeset, fn changeset ->
      if kept?(changeset), do: changeset, else: off(changeset)
    end)
    |> told(context)
  end

  @doc "`changeset` with nobody's trust."
  @spec off(Changeset.t()) :: Changeset.t()
  def off(changeset),
    do: Changeset.force_change_attributes(changeset, %{trusted_at: nil, trusted_by_id: nil})

  defp kept?(%{data: %{removed_at: removed_at}} = changeset) do
    now = Map.new([:type, :settings], &{&1, Changeset.get_attribute(changeset, &1)})

    is_nil(removed_at) and Changeset.get_argument(changeset, :untrust) != true and
      Trusted.may(now) == :ok
  end

  defp told(%{resource: Trigger, data: %{trusted_at: before}} = changeset, context) do
    Changeset.after_action(changeset, fn _changeset, trigger ->
      case {before, trigger.trusted_at} do
        {nil, %DateTime{}} -> line(trigger, :trusted, context)
        {%DateTime{}, nil} -> line(trigger, :untrusted, context)
        _as_it_was -> {:ok, trigger}
      end
    end)
  end

  defp told(changeset, _context), do: changeset

  defp line(trigger, kind, context) do
    line = %{
      trigger_id: trigger.id,
      workflow_id: trigger.workflow_id,
      title: trigger.title,
      kind: kind,
      by_id: id(context.actor)
    }

    with {:ok, _line} <-
           TriggerChange
           |> Changeset.for_create(:record, line, tenant: trigger.site_id, authorize?: false)
           |> Ash.create() do
      UnionSource.changed(trigger.site_id)
      {:ok, trigger}
    end
  end

  defp id(%{id: id}), do: id
  defp id(_nobody), do: nil
end
