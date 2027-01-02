# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Hear do
  @moduledoc """
  An event a trigger listens on arrived (`MishkaAutomation.Trigger :hear`): a CMS event, a named
  signal, a webhook call. It fires the trigger once (`MishkaAutomation.fire_trigger/3`) with the
  event's id and data, keeps when it last started a run, and hands the stored signal back in the
  record's `:signal` metadata.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.before_action(&hear/1)
    |> Changeset.after_action(fn changeset, trigger ->
      {:ok, Ash.Resource.put_metadata(trigger, :signal, changeset.context[:heard_signal])}
    end)
  end

  defp hear(%{data: trigger} = changeset) do
    given = %{
      source: Changeset.get_argument(changeset, :source),
      event_id: Changeset.get_argument(changeset, :event_id),
      payload: Changeset.get_argument(changeset, :payload) || %{},
      depth: Changeset.get_argument(changeset, :depth),
      once: Changeset.get_argument(changeset, :once),
      origin: Changeset.get_argument(changeset, :origin),
      touched: Changeset.get_argument(changeset, :touched),
      writer: Changeset.get_argument(changeset, :writer),
      counted: Changeset.get_argument(changeset, :counted)
    }

    case MishkaAutomation.fire_trigger(trigger, given, tenant: trigger.site_id, context: @engine) do
      {:ok, %{outcome: :started} = signal} ->
        changeset
        |> Changeset.force_change_attribute(:last_fired_at, DateTime.utc_now())
        |> Changeset.set_context(%{heard_signal: signal})

      {:ok, signal} ->
        Changeset.set_context(changeset, %{heard_signal: signal})

      {:error, error} ->
        Changeset.add_error(changeset, error)
    end
  end
end
