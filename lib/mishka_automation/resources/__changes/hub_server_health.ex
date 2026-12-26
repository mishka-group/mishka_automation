# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubServerHealth do
  @moduledoc """
  Moves an outside server's health (`MishkaAutomation.HubServer`), the hub's circuit breaker, as
  the row's own state, with no process of its own:

    * by default (a save, a resume): the server is `reading` again, its failures forgotten, and its
      `:read_tools` job is queued once the row is written;
    * `now: true` (`:refresh`, the job and "Refresh its tools"): its tools are read as the actor
      (`MishkaAutomation.Hub.Servers.read/2`) and kept, or the failure is counted;
    * `check: true` (`:check`, the minute's job and "Check now"): it is asked whether it answers
      (`MishkaAutomation.Hub.Servers.check/1`); a server whose tools were never read, or were read
      an hour ago or more, is read instead, so a tool the server changed is seen, and a person's
      confirmation of the old one no longer holds (ADR 0046). One each person signs in to is read
      again only when a person refreshes it: the job has no sign-in there;
    * `failed: true` (`:note_failure`, the door after a call that failed): one more failure;
    * `answered: true` (`:note_answer`, the door after an answer that followed failures).

  Each read and each check (never a call through the door) also keeps one line on the server's
  `checks`, newest first, the last `MishkaAutomation.HubServer.kept_checks/0`: when, whether it
  answered, answered slowly or missed, how long it took, and the failure's sentence. The lines are
  shaped by the server's `guardedstruct` (`checks`), and the list is written from the row the
  change read, so a Check now pressed while the minute's job checks the same server may keep one
  line of the two.

  A failure is counted in the database (`failures + 1`, an atomic update), so two failing calls
  at once count two; at `stop_after` the server is `unreachable`. The minute's job asks one that
  stays down less and less often (`retry_at`): after a tenth of the time it has been down, an hour
  at most, and never sooner than `try_again_after`. A call asks it once `try_again_after` has
  passed since the last time (`MishkaAutomation.Hub.Servers.call/4`), "Check now" at once. An
  answer closes it: `healthy`, or `slow` past half its time to give up. A paused
  server is never called: reading or checking one is refused with a sentence.

  The HTTP of `now` and `check` runs before the write, outside any transaction (the actions run
  with `transaction? false`), so no database connection waits on a server. Every move emits
  `MishkaAutomation.Hub.Servers.health_event/0`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.HubServer

  # How old a tool list may be, in seconds, before a check reads it again.
  @read_again 60 * 60

  # The longest a server that stays down waits for its next check, in seconds.
  @longest 60 * 60

  @impl true
  def change(changeset, opts, context) do
    from = changeset.data && Map.get(changeset.data, :health)

    changeset
    |> moved(Map.new(opts), context)
    |> Changeset.after_action(fn _changeset, server ->
      told(server, from, changeset.action_type)
      {:ok, server}
    end)
  end

  defp moved(changeset, %{now: true}, context) do
    case paused?(changeset) do
      true -> paused(changeset, gettext("It is paused, so its tool list cannot be read."))
      false -> Changeset.before_action(changeset, &read(&1, context.actor))
    end
  end

  defp moved(changeset, %{check: true}, context) do
    case {paused?(changeset), read_again?(changeset.data)} do
      {true, _again?} -> paused(changeset, gettext("It is paused, so the hub did not call it."))
      {false, true} -> Changeset.before_action(changeset, &read(&1, context.actor))
      {false, false} -> Changeset.before_action(changeset, &check/1)
    end
  end

  defp moved(changeset, %{failed: true}, _context),
    do: failure(changeset, Changeset.get_argument(changeset, :error))

  defp moved(changeset, %{answered: true}, _context),
    do: answer(changeset, Changeset.get_argument(changeset, :ms) || 0)

  defp moved(changeset, _queue, _context) do
    changeset
    |> Changeset.force_change_attributes(
      health: :reading,
      failures: 0,
      retry_at: nil,
      down_since: nil,
      last_error: nil
    )
    |> Changeset.after_action(fn _changeset, server ->
      AshOban.run_trigger(server, :read_tools, tenant: server.site_id)
      {:ok, server}
    end)
  end

  defp read_again?(%{tools_read_at: nil}), do: true

  defp read_again?(%{tools_read_at: at, auth: auth}),
    do: DateTime.diff(DateTime.utc_now(), at) >= @read_again and not Servers.per_person?(auth)

  defp paused?(%{data: %{health: :paused}, action: %{name: name}}) when name != :resume,
    do: true

  defp paused?(_changeset), do: false

  defp paused(changeset, sentence),
    do: Changeset.add_error(changeset, field: :health, message: sentence)

  defp read(changeset, actor) do
    server = changeset.data

    case Servers.read(server, actor) do
      {:ok, %{tools: tools, protocol_version: version, ms: ms} = read} ->
        changeset
        |> answer(ms)
        |> kept(ms, nil)
        |> shaped(Map.take(read, [:spec_facts, :offered]))
        |> Changeset.force_change_attributes(
          tools: tools,
          tools_read_at: DateTime.utc_now(),
          protocol_version: version
        )

      {:error, reason} ->
        missed(changeset, Servers.sentence(reason, server))
    end
  end

  defp check(changeset) do
    server = changeset.data

    case Servers.check(server) do
      {:ok, ms} -> changeset |> answer(ms) |> kept(ms, nil)
      {:error, reason} -> missed(changeset, Servers.sentence(reason, server))
    end
  end

  defp missed(changeset, sentence),
    do: changeset |> failure(sentence) |> kept(nil, sentence)

  # One more line of the server's health checks, newest first, through the server's own shape.
  defp kept(changeset, ms, error) do
    server = changeset.data

    line = %{
      at: DateTime.to_iso8601(DateTime.utc_now()),
      outcome: outcome(server, ms),
      ms: ms,
      error: error
    }

    shaped(changeset, %{
      checks: Enum.take([line | server.checks || []], HubServer.kept_checks())
    })
  end

  # What a read or a check keeps on the row, through the server's own shapes.
  defp shaped(changeset, held) do
    case HubServer.__guarded_change__(held) do
      {:ok, built} ->
        Changeset.force_change_attributes(changeset, Map.take(built, Map.keys(held)))

      {:error, _errors} ->
        Changeset.add_error(changeset,
          field: :checks,
          message: gettext("The hub could not keep this check.")
        )
    end
  end

  defp outcome(_server, nil), do: "missed"

  defp outcome(server, ms) do
    case Servers.answered_health(server, ms) do
      :slow -> "slow"
      :healthy -> "answered"
    end
  end

  defp answer(changeset, ms) do
    health =
      case changeset.data.health do
        :paused -> :paused
        _other -> Servers.answered_health(changeset.data, ms)
      end

    Changeset.force_change_attributes(changeset,
      health: health,
      failures: 0,
      retry_at: nil,
      down_since: nil,
      last_error: nil,
      last_ms: ms,
      checked_at: DateTime.utc_now()
    )
  end

  # A server that is still being read has no answer to live on, so its first failure ends the
  # reading; one that answered before is given `stop_after` failures.
  defp failure(changeset, sentence) do
    changeset
    |> Changeset.force_change_attributes(last_error: sentence, checked_at: DateTime.utc_now())
    |> Changeset.atomic_update(:failures, Ash.Expr.expr(failures + 1))
    |> Changeset.atomic_update(
      :health,
      Ash.Expr.expr(
        if failures + 1 >= stop_after or health == :reading, do: :unreachable, else: health
      )
    )
    |> Changeset.atomic_update(
      :retry_at,
      Ash.Expr.expr(
        if failures + 1 >= stop_after or health == :reading,
          do:
            datetime_add(
              now(),
              fragment(
                "greatest(?, least(?, coalesce(extract(epoch from (now() at time zone 'utc') - ?) / 10, 0)))::integer",
                try_again_after,
                ^@longest,
                down_since
              ),
              :second
            ),
          else: retry_at
      )
    )
    |> Changeset.atomic_update(
      :down_since,
      Ash.Expr.expr(
        if (failures + 1 >= stop_after or health == :reading) and is_nil(down_since),
          do: now(),
          else: down_since
      )
    )
  end

  defp told(_server, _from, :create), do: :ok
  defp told(server, from, _type), do: Servers.told(server, from)
end
