# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutCard do
  @moduledoc """
  Makes a decision wait a card when it opens (#30, ADR 0007): reads its run and the definition
  the run follows (`MishkaAutomation.Engine.Advance.definition/2`), its branch too when it is in one, and puts what the deck filters
  and counts on (`card_class`, `risk_class`, `title`, `asked`, `urgent`), the card's own map
  (`MishkaAutomation.Decisions.Card`), its end time and its first reminder. A step that asks again after
  "Ask for changes" carries that note and who wrote it on its new card (`changes`), one read more
  for a step that is not visited the first time.

  The end time is the step's own when it set one; else the workflow's `card_wait_hours`, else the
  site's `automation.cards.ends_after`, never later than the limit the engine already put on the
  wait. The first reminder comes after the workflow's `remind_after_minutes`, else the site's
  `automation.cards.remind_after`, and never when it is `0`
  (`MishkaAutomation.Decisions.Settings.get/2`). A timer is left as it is, and so are a level
  card, whose request makes its own card (`MishkaAutomation.Resources.Changes.AskLevel`), an
  alert's card (`MishkaAutomation.Alert.Deliver`), an MCP hub call's card
  (`MishkaAutomation.Hub.Call`), a share request's (`MishkaAutomation.Knowledge.ShareCard`) and a
  cap's (`MishkaAutomation.Spend.CapCard`). When the run or its
  definition cannot be read, the card keeps the step's words and is an Approval
  (`MishkaAutomation.CardClass.fallback/0`), so a decision never fails to open, and the
  log has a warning.
  """

  use Ash.Resource.Change

  require Ash.Query
  require Logger

  alias MishkaAutomation.CardClass
  alias MishkaAutomation.Decisions.{Card, Settings}
  alias MishkaAutomation.Engine.Advance
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.People
  alias MishkaAutomation.Resources.Changes.Helpers

  @impl true
  def change(changeset, _opts, _context) do
    case {Ash.Changeset.get_attribute(changeset, :kind),
          Ash.Changeset.get_attribute(changeset, :purpose)} do
      {:decision, purpose} when purpose in [:level, :alert, :hub, :share, :cap, :extension] ->
        changeset

      {:decision, _step} ->
        Ash.Changeset.before_action(changeset, &put/1)

      _timer ->
        changeset
    end
  end

  # A branch keeps what its own steps answered, which the run does not have before the group ends.
  defp branch(%{attributes: %{branch_id: id}}, opts) when is_binary(id),
    do: Ash.get(MishkaAutomation.Branch, id, opts)

  defp branch(_changeset, _opts), do: {:ok, nil}

  # What the last answer of the step asked to change, when it asks again because of it.
  defp changes(%{attributes: %{visit: visit} = attributes}, opts) when visit > 1 do
    MishkaAutomation.Wait
    |> Ash.Query.filter(run_id == ^attributes.run_id and step_id == ^attributes.step_id)
    |> Ash.Query.filter(kind == :decision and state == :answered and visit < ^visit)
    |> of_branch(Map.get(attributes, :branch_id))
    |> Ash.Query.sort(visit: :desc, answered_at: :desc)
    |> Ash.Query.select([:answer, :answered_by_id])
    |> Ash.Query.limit(1)
    |> Ash.read_one(opts)
    |> asked_for()
  end

  defp changes(_first_time, _opts), do: nil

  defp of_branch(query, nil), do: Ash.Query.filter(query, is_nil(branch_id))
  defp of_branch(query, id), do: Ash.Query.filter(query, branch_id == ^id)

  defp asked_for({:ok, %{answer: %{"answer" => "changes", "note" => "" <> note}} = last}) do
    by = [last.answered_by_id] |> People.by_id(nil) |> Map.get(last.answered_by_id)
    %{"note" => String.slice(note, 0, 2_000), "by" => by && by.name}
  end

  defp asked_for(_no_changes), do: nil

  defp put(changeset) do
    decision = Ash.Changeset.get_attribute(changeset, :decision) || %{}
    opts = [tenant: changeset.tenant, authorize?: false]
    now = DateTime.utc_now()

    {card, class, workflow, site_id} =
      with {:ok, run} <-
             Ash.get(
               MishkaAutomation.Run,
               changeset.attributes.run_id,
               Keyword.put(opts, :load, workflow: :project)
             ),
           {:ok, definition} <- Advance.definition(run, opts),
           step_id = Ash.Changeset.get_attribute(changeset, :step_id),
           {:ok, branch} <- branch(changeset, opts),
           asked = Map.put(Value.string_keys(decision), "changes", changes(changeset, opts)),
           {:ok, card, class} <- Card.build(asked, definition, step_id, run, branch) do
        {card, class, run.workflow, run.site_id}
      else
        unread ->
          Logger.warning(
            "[mishka_automation] the card of step #{Ash.Changeset.get_attribute(changeset, :step_id)} opened with its own words alone: #{Raised.kinds(unread)}"
          )

          {plain(decision), CardClass.fallback(), nil, changeset.tenant}
      end

    defaults = Settings.get(site_id, workflow)
    until = until(changeset, card, defaults, now)

    Ash.Changeset.force_change_attributes(changeset, %{
      decision: Map.put(card, "expires_at", until),
      card_class: class,
      risk_class: card["risk_class"],
      title: card["title"],
      asked: card["answered_by"] || [],
      urgent: card["urgent"] == true,
      until: until,
      remind_at: Helpers.remind_at(now, defaults)
    })
  end

  defp plain(decision) do
    given = Value.string_keys(decision)
    Map.merge(given, %{"title" => String.slice(given["prompt"] || "", 0, 160), "next" => []})
  end

  # A step that set its own time keeps the end the engine put; otherwise the workflow's or the
  # site's, held to that end.
  defp until(changeset, card, defaults, now) do
    given = Ash.Changeset.get_attribute(changeset, :until)

    case card["expires_at"] do
      nil ->
        Helpers.earliest(DateTime.add(now, defaults.ends_after * 3600, :second), given)

      _own ->
        given
    end
  end
end
