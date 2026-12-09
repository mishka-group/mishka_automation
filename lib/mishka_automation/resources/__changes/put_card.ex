# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutCard do
  @moduledoc """
  Makes a decision wait a card when it opens (#30, ADR 0007): reads its run and the definition
  the run follows (`MishkaAutomation.Engine.Advance.definition/2`), and puts what the deck filters
  and counts on (`card_class`, `risk_class`, `title`, `asked`), the card's own map
  (`MishkaAutomation.Decisions.Card`), its end time and its first reminder.

  The end time is the step's own when it set one; else the workflow's `limits.card_hours`, else
  the site's `automation.cards.ends_after` (`MishkaAutomation.Decisions.Settings`), never later
  than the limit the engine already put on the wait. A timer is left as it is, and so is a level
  card, whose request makes its own card (`MishkaAutomation.Resources.Changes.AskLevel`). When the run or its
  definition cannot be read, the card keeps the step's words and is an Outside action, so a
  decision never fails to open.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Decisions.{Card, Settings}
  alias MishkaAutomation.Engine.Advance

  @impl true
  def change(changeset, _opts, _context) do
    case {Ash.Changeset.get_attribute(changeset, :kind),
          Ash.Changeset.get_attribute(changeset, :purpose)} do
      {:decision, :level} -> changeset
      {:decision, _step} -> Ash.Changeset.before_action(changeset, &put/1)
      _timer -> changeset
    end
  end

  defp put(changeset) do
    decision = Ash.Changeset.get_attribute(changeset, :decision) || %{}
    opts = [tenant: changeset.tenant, authorize?: false]
    now = DateTime.utc_now()

    {card, class, card_hours, site_id} =
      with {:ok, run} <-
             Ash.get(
               MishkaAutomation.Run,
               changeset.attributes.run_id,
               Keyword.put(opts, :load, workflow: :project)
             ),
           {:ok, definition} <- Advance.definition(run, opts),
           step_id = Ash.Changeset.get_attribute(changeset, :step_id),
           {:ok, card, class} <- Card.build(decision, definition, step_id, run) do
        {card, class, definition.limits.card_hours, run.site_id}
      else
        _unread -> {plain(decision), "out", nil, changeset.tenant}
      end

    defaults = Settings.get(site_id)
    until = until(changeset, card, card_hours, defaults, now)

    Ash.Changeset.force_change_attributes(changeset, %{
      decision: Map.put(card, "expires_at", until),
      card_class: class,
      risk_class: card["risk_class"],
      title: card["title"],
      asked: card["answered_by"] || [],
      until: until,
      remind_at: remind_at(now, defaults)
    })
  end

  defp plain(decision) do
    given = Map.new(decision, fn {key, value} -> {to_string(key), value} end)
    Map.merge(given, %{"title" => String.slice(given["prompt"] || "", 0, 160), "next" => []})
  end

  # A step that set its own time keeps the end the engine put; otherwise the workflow's or the
  # site's, held to that end.
  defp until(changeset, card, card_hours, defaults, now) do
    given = Ash.Changeset.get_attribute(changeset, :until)

    case card["expires_at"] do
      nil ->
        hours = Settings.card_hours(nil, card_hours, defaults)
        earliest(DateTime.add(now, hours * 3600, :second), given)

      _own ->
        given
    end
  end

  defp earliest(at, nil), do: at
  defp earliest(at, given), do: if(DateTime.compare(at, given) == :gt, do: given, else: at)

  defp remind_at(_now, %{remind_after: 0}), do: nil
  defp remind_at(now, %{remind_after: minutes}), do: DateTime.add(now, minutes * 60, :second)
end
