# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Held do
  @moduledoc """
  The starts a limit on words from outside holds (#392, `MishkaAutomation.Guard.Limits`): runs with `held_for: :guard`
  (`MishkaAutomation.Resources.Fragments.RunGuard`), so nothing of them is lost and nothing of them has run.

    * The first one of a door on a day opens its one card in Decisions (`told/2`): "Let them begin" or "Leave them". Later
      ones of that day open none.
    * The answer is for all that wait at the door then (`answered/3`): they begin in their turn, or end and never do.
    * Those held for the day's number or its money begin by themselves in the next day, and count in its number (`due/1`, each
      five minutes).

  Letting them begin lifts the limit alone: their words keep their mark, and every rule of `MishkaAutomation.Guard.Floor`
  holds as before.

  ## Telemetry

    * `[:mishka_cms, :automation_guard, :let_go]` (`let_go_event/0`) for the starts of a door that were let begin or left, with the
      measurement `:count` and the metadata `:site_id`, `:trigger_id` and `:way` (`:begin`, `:left`, `:next_day`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{API, Run, SiteClock, Wait, Workflow}
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Guard.{Counts, Limits}
  alias MishkaAutomation.Resources.Actions.ReleaseHeld
  alias MishkaAutomationWeb.Routes

  @let_go [:mishka_cms, :automation_guard, :let_go]
  @plugin "Guard"

  @doc "The telemetry event of held starts that were let begin or left, see the moduledoc."
  @spec let_go_event() :: [atom()]
  def let_go_event, do: @let_go

  @doc "The name these cards are asked under."
  @spec plugin() :: String.t()
  def plugin, do: @plugin

  @doc "A start of `trigger` was held with `said`: the door's card of the day opens with the first of them."
  @spec told(map(), String.t()) :: :ok
  def told(%{id: id, site_id: site_id} = trigger, said) do
    key = "#{id}:#{SiteClock.today(site_id)}"

    if Counts.first?({site_id, id, "card"}) and not asked?(site_id, key),
      do: {:ok, _card} = trigger |> card(key, said) |> API.ask_person()

    :ok
  end

  defp asked?(site_id, key) do
    Wait
    |> Ash.Query.filter(
      purpose == :extension and fragment("?->'extension'->>'name' = ?", decision, ^@plugin) and
        fragment("?->'extension'->>'key' = ?", decision, ^key)
    )
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp card(trigger, key, said) do
    workflow = Ash.get!(Workflow, trigger.workflow_id, tenant: trigger.site_id, authorize?: false)
    name = String.slice(workflow.name, 0, 90)

    %{
      site_id: trigger.site_id,
      extension: @plugin,
      key: key,
      title: plain("default", gettext_noop("Messages wait at \"{$workflow}\""), workflow: name),
      question:
        plain(
          "default",
          gettext_noop(
            "Messages from outside the site wait at \"{$trigger}\". A yes lets all that wait there now begin, a no ends them."
          ),
          trigger: trigger.title
        ),
      why: said,
      asks: asks(workflow.owner_id),
      workflow: name,
      link: Routes.workflow_path(workflow.id, "triggers")
    }
  end

  defp asks(nil), do: ["permission:" <> Audience.reads_all_name()]
  defp asks(owner), do: ["user:" <> owner | asks(nil)]

  @doc "A person answered the card of the door of `trigger_id`: all that wait there begin (`:begin`) or end (`:left`). How many they were."
  @spec answered(String.t(), String.t(), :begin | :left) :: non_neg_integer()
  def answered(site_id, trigger_id, :begin) do
    count = site_id |> held(trigger_id) |> go_on(site_id) |> length()
    gone(site_id, trigger_id, :begin, count)
    :ok = release(site_id)
    count
  end

  def answered(site_id, trigger_id, :left) do
    ended =
      site_id
      |> held(trigger_id)
      |> Ash.bulk_update!(:too_old, %{reason: gettext("A person left it alone.")}, bulk(site_id))
      |> Map.fetch!(:records)

    Enum.each(ended, &Lines.run_cancelled/1)
    gone(site_id, trigger_id, :left, length(ended))
    length(ended)
  end

  defp held(_site_id, trigger_id),
    do: Ash.Query.filter(Run, trigger_id == ^trigger_id and state == :held and held_for == :guard)

  defp go_on(query, site_id),
    do: query |> Ash.bulk_update!(:guard_over, %{}, bulk(site_id)) |> Map.fetch!(:records)

  defp bulk(site_id),
    do: [
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic, :atomic_batches, :stream],
      return_records?: true,
      notify?: true
    ]

  @doc "The starts of `site_id` whose time to begin by themselves came wait their turn now, and count in the new day."
  @spec due(String.t()) :: :ok
  def due(site_id) do
    now = DateTime.utc_now()

    Run
    |> Ash.Query.filter(state == :held and held_for == :guard and held_until <= ^now)
    |> go_on(site_id)
    |> Enum.frequencies_by(& &1.trigger_id)
    |> Enum.each(fn {trigger_id, count} ->
      :ok = Limits.begun(site_id, trigger_id, count)
      gone(site_id, trigger_id, :next_day, count)
    end)
  end

  defp gone(_site_id, _trigger_id, _way, 0), do: :ok

  defp gone(site_id, trigger_id, way, count) do
    :telemetry.execute(@let_go, %{count: count}, %{
      site_id: site_id,
      trigger_id: trigger_id,
      way: way
    })
  end

  @doc "Lets begin what may now on `site_id`, and queues the next pass for what waits for its minute."
  @spec release(String.t()) :: :ok
  def release(site_id) do
    :ok = ReleaseHeld.release(site_id, net?: true)
  end
end
