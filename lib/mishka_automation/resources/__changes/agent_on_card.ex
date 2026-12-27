# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AgentOnCard do
  @moduledoc """
  What the agent that asked writes on its own waiting MCP hub card (`MishkaAutomation.Wait`,
  #13), kept in the card's `decision`:

    * `say: :line` (`:agent_add_line`): one more line under its request, in `"lines"`, each
      `%{"text", "by", "at"}`, at most `most/0`. What a yes runs and the card's time stay as they
      were;
    * `say: :back` (`:agent_take_back`): the card ends as `:taken_back` now, with
      `"taken_back"` (`%{"why", "by"}`), and nobody answers it any more.

  When the outside server its tools are of was removed, `say: :gone` (`:server_removed`) ends it as
  `:cancelled` the same way, with `"gone"` (`%{"server"}`): what it asks can't happen any more. That
  one ends the card of a run's step too.

  When the person it acts as may use the hub no more, `say: :person_gone` (`:person_gone`) ends it as
  `:cancelled` with `"gone"` (`%{"person" => true}`).

  When the key or sign-in that asked is no more, `say: :client_gone` (`:client_gone`) ends it as
  `:cancelled` with `"gone"` (`%{"key" => "revoked" | "ended" | "sign_in"}`).

  When the window a person tried the call in was closed, `say: :closed` (`:window_closed`) ends it
  as `:taken_back` with `"window_closed"` (`MishkaAutomation.Hub.TriedCard`).

  When the record it asks about changed while it waited, `say: :again` (`:draw_again`) puts the
  values of now, and the record's name of now in its title, in place of the card's own and counts the drawing (`"drawn"`); its call keeps the marks
  of the same look (`MishkaAutomation.HubCall :hold_to`), in one transaction, so a yes is never
  held to a record the card does not show. The card of a run's step that calls an outside server's tool
  is drawn again the same way, and holds its own mark.

  The action locks the card first (`get_and_lock_for_update`), so an answer that was given before
  wins and a line is never lost to another one written at the same moment. A person who read the
  card before a line came is asked to read it again (`MishkaAutomationWeb.Decisions.Press`). Whose
  card it is, `MishkaAutomation.Hub.AskedCard` asks before. The agent's words stand on one line, with
  no letter nobody sees (`MishkaAutomation.Tools.Handed.clean/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidArgument
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.Tools.Handed

  @most 5

  @doc "How many lines an agent adds to one card at most."
  @spec most() :: pos_integer()
  def most, do: @most

  @impl true
  def change(changeset, opts, _context),
    do: Changeset.before_action(changeset, &written(&1, &1.data, opts[:say]))

  defp written(%{valid?: false} = changeset, _card, _say), do: changeset

  defp written(changeset, %{state: :open, purpose: :hub} = card, say),
    do: said(say, changeset, card.decision || %{})

  defp written(changeset, %{state: :open} = card, :again) do
    decision = card.decision || %{}
    now = Map.merge(decision, Changeset.get_argument(changeset, :shown))
    put(changeset, now, "drawn", drawn_once_more(decision))
  end

  defp written(changeset, %{state: :open} = card, :gone),
    do: said(:gone, changeset, card.decision || %{})

  defp written(changeset, _answered_or_ended, _say),
    do:
      refused(
        changeset,
        gettext_noop("This question is not waiting any more: it was answered or it ended.")
      )

  defp said(:line, changeset, decision) do
    lines = decision["lines"] || []

    case length(lines) do
      @most ->
        refused(
          changeset,
          gettext_noop("This question has {$most} added lines, the most it holds.")
        )

      _room ->
        line = %{
          "text" => changeset |> Changeset.get_argument(:line) |> Handed.clean(),
          "by" => Changeset.get_argument(changeset, :agent),
          "at" => DateTime.to_iso8601(DateTime.utc_now())
        }

        put(changeset, decision, "lines", lines ++ [line])
    end
  end

  defp said(:back, changeset, decision) do
    back = %{
      "why" => changeset |> Changeset.get_argument(:why) |> Handed.clean(),
      "by" => Changeset.get_argument(changeset, :agent)
    }

    changeset |> put(decision, "taken_back", back) |> ended(:taken_back)
  end

  defp said(:again, changeset, decision) do
    call = Changeset.get_argument(changeset, :call)
    seen = Changeset.get_argument(changeset, :seen)

    now = Map.merge(decision, Changeset.get_argument(changeset, :shown))
    title = Asked.title(now["tool"], now)

    changeset
    |> Changeset.force_change_attributes(%{
      title: title,
      decision: Map.merge(now, %{"title" => title, "drawn" => drawn_once_more(decision)})
    })
    |> Changeset.after_action(fn _changeset, card ->
      call
      |> Changeset.for_update(:hold_to, %{pending: Map.put(call.pending, "seen", seen)},
        authorize?: false,
        tenant: call.site_id
      )
      |> Ash.update()
      |> case do
        {:ok, _held} -> {:ok, card}
        {:error, error} -> {:error, error}
      end
    end)
  end

  defp said(:gone, changeset, decision) do
    gone = %{"server" => Changeset.get_argument(changeset, :server)}
    changeset |> put(decision, "gone", gone) |> ended(:cancelled)
  end

  defp said(:person_gone, changeset, decision),
    do: changeset |> put(decision, "gone", %{"person" => true}) |> ended(:cancelled)

  defp said(:client_gone, changeset, decision) do
    gone = %{"key" => Changeset.get_argument(changeset, :how)}
    changeset |> put(decision, "gone", gone) |> ended(:cancelled)
  end

  defp said(:closed, changeset, decision),
    do: changeset |> put(decision, "window_closed", true) |> ended(:taken_back)

  defp drawn_once_more(decision), do: (decision["drawn"] || 1) + 1

  defp ended(changeset, state) do
    Changeset.force_change_attributes(changeset, %{
      state: state,
      until: DateTime.utc_now(),
      remind_at: nil
    })
  end

  defp put(changeset, decision, key, value),
    do: Changeset.force_change_attribute(changeset, :decision, Map.put(decision, key, value))

  defp refused(changeset, sentence),
    do:
      Changeset.add_error(
        changeset,
        InvalidArgument.exception(field: :call, message: plain("default", sentence, most: @most))
      )
end
