# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutEvidence do
  @moduledoc """
  Puts one line of an open request's gate on record (#37, "Put the proof on record", "Set the
  expiry date"), in its card's `evidence`, with the person who put it and when; or takes it off
  (`off`). The people are kept by id, with the name every reader of the site may read
  (`MishkaAutomation.People.kept/1`: "A master" for a master). Only the lines a person records may be put (`MishkaAutomation.Workflow.Trust.person_lines/0`):
  the others are measured. A line needs what was done or seen; the expiry date needs a day still
  to come, at most three months ahead (`MishkaAutomation.Workflow.Trust.latest_end/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.People
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Workflow.Trust
  alias MishkaCmsCore.Localized

  @impl true
  def change(changeset, _opts, context) do
    line = Changeset.get_argument(changeset, :line)

    case refusal(changeset, line) do
      nil -> put(changeset, line, context.actor)
      {field, message} -> Changeset.add_error(changeset, field: field, message: message)
    end
  end

  defp refusal(%{data: %{purpose: purpose, state: state}}, _line)
       when purpose != :level or state != :open,
       do: {:line, gettext("This request is answered already.")}

  defp refusal(changeset, line) do
    cond do
      line not in Trust.person_lines() ->
        {:line,
         gettext("This line is measured from the runs. It cannot be put on record by hand.")}

      Changeset.get_argument(changeset, :off) ->
        nil

      line == "expiry" ->
        expiry(Changeset.get_argument(changeset, :until))

      blank?(Changeset.get_argument(changeset, :text)) ->
        {:text, gettext("This is needed.")}

      true ->
        nil
    end
  end

  defp expiry(nil), do: {:until, gettext("This is needed.")}

  defp expiry(until) do
    now = DateTime.utc_now()

    cond do
      DateTime.compare(until, now) != :gt ->
        {:until, gettext("Choose a day still to come.")}

      DateTime.compare(until, Trust.latest_end(now)) == :gt ->
        {:until, gettext("Three months is the longest a raise may last.")}

      true ->
        nil
    end
  end

  defp blank?(text), do: is_nil(text) or String.trim(text) == ""

  defp put(changeset, line, actor) do
    decision = changeset.data.decision || %{}
    recorded = decision["evidence"] || %{}

    recorded =
      if Changeset.get_argument(changeset, :off),
        do: Map.delete(recorded, line),
        else: Map.put(recorded, line, entry(changeset, line, actor))

    Changeset.force_change_attribute(
      changeset,
      :decision,
      Map.put(decision, "evidence", recorded)
    )
  end

  defp entry(changeset, "expiry", actor) do
    until = Changeset.get_argument(changeset, :until)

    actor
    |> stamp()
    |> Map.merge(%{
      "until" => DateTime.to_iso8601(until),
      "text" =>
        plain(
          "default",
          gettext_noop("The raise ends on {$day}. Then it goes back to level {$from}."),
          day: Localized.date(until, :yMMMd, time_zone: SiteClock.zone(changeset.data)),
          from: changeset.data.decision["from"]
        )
    })
  end

  defp entry(changeset, _line, actor) do
    by_id = Changeset.get_argument(changeset, :by_id)

    actor
    |> stamp()
    |> Map.merge(%{
      "text" => String.trim(Changeset.get_argument(changeset, :text)),
      "at" => Changeset.get_argument(changeset, :at),
      "by_id" => by_id,
      "by" => get_in(People.by_id([by_id], nil), [by_id, :name]),
      "link" => Changeset.get_argument(changeset, :link)
    })
  end

  defp stamp(actor) do
    %{
      "put_by_id" => actor && actor.id,
      "put_by" => People.kept(actor),
      "put_at" => DateTime.to_iso8601(DateTime.utc_now())
    }
  end
end
