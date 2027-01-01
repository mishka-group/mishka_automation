# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.FollowZone do
  @moduledoc """
  Works out again when everything that follows a site's time zone comes next, once that zone changed
  (`MishkaAutomation.Trigger :follow_zone`, `MishkaAutomation.Hooks.SiteZone`): the schedules on "Same as
  the site", the knowledge sources that capture by themselves and the bots with a schedule, of the site in
  `site_id`, of every site without one. A schedule that names its own zone stays as it is.

  A time that has come already is left to its own job, so nothing is skipped and nothing runs twice.
  It runs as a server starts too, for a zone whose summer time the server's own data tells anew.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.{Bot, KnowledgeSource, SiteClock, Trigger}
  alias MishkaAutomation.Knowledge.Sources
  alias MishkaAutomation.Triggers.Clock

  @impl true
  def run(input, _opts, _context) do
    now = DateTime.utc_now()
    opts = [tenant: input.arguments[:site_id], authorize?: false]

    with :ok <- each(schedules(now), opts, &schedule(&1, now)),
         :ok <- each(sources(now), opts, &source(&1, now)),
         do: each(bots(now), opts, &bot(&1, now))
  end

  defp schedules(now) do
    Trigger
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(
      type == "schedule" and on == true and is_nil(removed_at) and next_at > ^now and
        fragment("coalesce(nullif(? ->> 'timezone', ''), 'site') = 'site'", settings)
    )
  end

  defp schedule(%{settings: %{"cron" => cron}} = trigger, now) do
    next = Clock.next(cron, SiteClock.zone(trigger.site_id), now)
    moved(trigger, :fired, :next_at, next)
  end

  defp schedule(_no_line, _now), do: :ok

  defp sources(now) do
    KnowledgeSource
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(on == true and is_nil(archived_at) and next_run_at > ^now)
  end

  defp source(source, now),
    do: moved(source, :ran, :next_run_at, Sources.next_run(source.every, source.site_id, now))

  defp bots(now) do
    Bot
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(not is_nil(schedule) and next_wake_at > ^now)
  end

  defp bot(bot, now) do
    next = Clock.next(bot.schedule, SiteClock.zone(bot.site_id), now)
    moved(bot, :timed, :next_wake_at, next)
  end

  defp each(query, opts, move) do
    query
    |> Ash.stream!(opts)
    |> Enum.reduce_while(:ok, fn record, :ok ->
      case move.(record) do
        {:error, error} -> {:halt, {:error, error}}
        _moved -> {:cont, :ok}
      end
    end)
  end

  defp moved(record, action, field, next) do
    case is_nil(next) or DateTime.compare(Map.fetch!(record, field), next) == :eq do
      true ->
        :ok

      false ->
        Ash.update(record, %{field => next},
          action: action,
          tenant: record.site_id,
          authorize?: false
        )
    end
  end
end
