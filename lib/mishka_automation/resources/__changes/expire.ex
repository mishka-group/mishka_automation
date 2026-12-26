# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Expire do
  @moduledoc """
  `MishkaAutomation.Wait :expire`: its time came. What it does depends on the run or branch that
  waits on it, read once in the action:

    * it waits: the wait expires and wakes it (`MishkaAutomation.Resources.Changes.EmitWaitEnded`),
      unless the wait is a person's card that goes on to someone else (below);
    * it has ended (its gate skipped it, its run finished, failed or was stopped): the wait closes as
      `cancelled` and wakes nothing. The gate's or the run's own close would have closed it after
      commit; a time that comes first is not an error, and the scheduler stops picking it;
    * its job has not parked it yet (a short delay or backoff whose time came while the job that
      opened it still writes): the wait stays open, and the trigger's scheduler looks again at the
      next minute.

  A request to go up (`purpose: :level`) has no run: it expires, and its workflow's history keeps
  an `expired` line (`MishkaAutomation.Resources.Changes.LevelRequestEnded`).

  ## When a card ends (#30)

  A card nobody answered in time stops its run, unless its workflow's `card_then` is `next` or
  `owner`, or, when the workflow keeps the default `stop`, its site's `automation.cards.on_end`
  (`MishkaAutomation.Decisions.Settings`) is. Then the card stays open and goes to:

    * `next`: the next person in the list of who may answer it
      (`MishkaAutomation.Decisions.People.may_answer/2`, by email), after the one it was last given
      to, or the first;
    * `owner`: the workflow's owner, who is added to the people who may answer it.

  It gets a new end time as long as the one it had (held to the run's time limit when waiting
  counts) and a first reminder after the workflow's `remind_after_minutes`, else the site's
  (`MishkaAutomation.Decisions.Settings.get/2`), the count of its reminders from zero; the person is told
  (`MishkaAutomation.Decisions.Notices.given/2`), and the journal says so. With nobody left (the list ran out, the owner had it already, no owner, no time left), it
  ends and the run stops.

  ## Telemetry

    * `[:mishka_cms, :automation_wait, :skipped]` when the time came and woke nothing, with
      `:site_id`, `:run_id`, `:wait_id` and `:why` (`:waiter_ended` or `:waiter_busy`);
      measurement `:count` (`1`).
    * `[:mishka_cms, :automation_card, :passed_on]` when an ended card went to someone else, with
      `:site_id`, `:run_id`, `:wait_id`, `:to_id` and `:rule` (`"next"` or `"owner"`); measurement
      `:count` (`1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.{Notices, People, Settings}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Resources.Changes.Helpers

  @ended [:succeeded, :failed, :cancelled, :skipped]

  @impl true
  def change(%{data: %{purpose: purpose}} = changeset, _opts, _context)
      when purpose in [:alert, :hub, :share, :cap, :extension],
      do: changeset

  def change(%{data: %{purpose: :level}} = changeset, _opts, context),
    do:
      MishkaAutomation.Resources.Changes.LevelRequestEnded.change(
        changeset,
        [how: :expired],
        context
      )

  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case changeset.data |> waiter() |> waits() do
        {:waiting, run} -> pass_on(changeset, run)
        why -> skip(changeset, why)
      end
    end)
  end

  defp waiter(%{branch_id: nil} = wait) do
    with {:ok, run} <- read(MishkaAutomation.Run, wait.run_id, wait), do: {:ok, run, run}
  end

  defp waiter(wait) do
    with {:ok, branch} <- read(MishkaAutomation.Branch, wait.branch_id, wait),
         {:ok, run} <- read(MishkaAutomation.Run, wait.run_id, wait),
         do: {:ok, branch, run}
  end

  defp read(resource, id, wait),
    do: Ash.get(resource, id, action: :engine_read, tenant: wait.site_id, authorize?: false)

  defp waits({:ok, %{state: :waiting}, run}), do: {:waiting, run}
  defp waits({:ok, %{state: state}, _run}) when state in @ended, do: :waiter_ended
  defp waits({:ok, _not_parked_yet, _run}), do: :waiter_busy
  defp waits({:error, _gone}), do: :waiter_ended

  defp skip(changeset, why) do
    wait = changeset.data

    :telemetry.execute([:mishka_cms, :automation_wait, :skipped], %{count: 1}, %{
      site_id: wait.site_id,
      run_id: wait.run_id,
      wait_id: wait.id,
      why: why
    })

    Ash.Changeset.force_change_attribute(changeset, :state, state_after(why))
  end

  defp state_after(:waiter_ended), do: :cancelled
  defp state_after(:waiter_busy), do: :open

  defp pass_on(%{data: %{kind: :decision, purpose: purpose} = wait} = changeset, run)
       when purpose in [:step, :level_gate, :review] do
    run = Ash.load!(run, :workflow, tenant: run.site_id, authorize?: false)
    rule = rule(run)

    with true <- rule in ["next", "owner"],
         {:ok, person} <- person(rule, wait, run),
         {:ok, until} <- until(wait, run) do
      changeset
      |> Ash.Changeset.force_change_attributes(given(wait, run, rule, person, until))
      |> Ash.Changeset.after_action(fn _changeset, passed ->
        passed_on(passed, rule, person)
        {:ok, passed}
      end)
    else
      _nobody -> changeset
    end
  end

  defp pass_on(changeset, _run), do: changeset

  defp rule(%{workflow: %{card_then: then}}) when then in [:next, :owner],
    do: Atom.to_string(then)

  defp rule(run), do: Settings.get(run.site_id).on_end

  defp person("next", wait, _run) do
    people = People.may_answer(wait)

    at =
      case Enum.find_index(people, &(&1.id == wait.given_to_id)) do
        nil -> 0
        index -> index + 1
      end

    found(Enum.at(people, at))
  end

  defp person("owner", wait, run) do
    case run.workflow.owner_id do
      nil -> :none
      id when id == wait.given_to_id -> :none
      id -> MishkaCmsCore.Accounts.User |> Ash.get(id, authorize?: false) |> found()
    end
  end

  defp found(nil), do: :none
  defp found({:error, _gone}), do: :none
  defp found({:ok, person}), do: {:ok, person}
  defp found(person), do: {:ok, person}

  # As long as the card had, held to the run's limit when waiting counts; none left ends it.
  defp until(wait, run) do
    now = DateTime.utc_now()
    span = max(DateTime.diff(wait.until || now, wait.inserted_at, :second), 60)
    until = Helpers.earliest(DateTime.add(now, span, :second), limit(run))

    case DateTime.compare(until, now) do
      :gt -> {:ok, until}
      _passed -> :none
    end
  end

  defp limit(%{waiting_counts: true, deadline_at: deadline}), do: deadline
  defp limit(_run), do: nil

  defp given(wait, run, rule, person, until) do
    answered_by = answered_by(rule, wait.decision["answered_by"] || [], person)
    now = DateTime.utc_now()

    %{
      state: :open,
      until: until,
      given_to_id: person.id,
      given_by_id: nil,
      given_at: now,
      given_note: gettext("Nobody answered in time."),
      asked: answered_by,
      decision:
        Map.merge(wait.decision, %{
          "answered_by" => answered_by,
          "expires_at" => DateTime.to_iso8601(until)
        }),
      remind_at: Helpers.remind_at(now, Settings.get(wait.site_id, run.workflow)),
      reminders_sent: 0
    }
  end

  defp answered_by("owner", named, person), do: Enum.uniq(named ++ ["user:#{person.id}"])
  defp answered_by(_next, named, _person), do: named

  defp passed_on(wait, rule, person) do
    Notices.given(wait, nil)
    :ok = Lines.card_passed(wait, person, rule)

    AshOban.run_trigger(wait, :expire,
      scheduled_at: wait.until,
      unique: [period: :infinity, states: [:available, :scheduled, :retryable]]
    )

    :telemetry.execute([:mishka_cms, :automation_card, :passed_on], %{count: 1}, %{
      site_id: wait.site_id,
      run_id: wait.run_id,
      wait_id: wait.id,
      to_id: person.id,
      rule: rule
    })
  end
end
