# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EmitWaitEnded do
  @moduledoc """
  Emits `:wait_ended` (`MishkaAutomation.Engine.Signals`) once a `MishkaAutomation.Wait` of a run has
  ended, or `:branch_wait_ended` for a wait opened inside a branch, with
  what the waiting step is handed: the person's answer as they gave it (`%{"answer" => "approved"}`
  to an approval, `%{"answer" => %{…the form…}}` to a question), `%{}` after a timer,
  `%{"timeout" => true}` when nobody answered in time (or the run a "Run another workflow" step
  waits for did not end before its own run's time limit), how that run ended
  (`MishkaAutomation.Resources.Changes.ChildEnded`), or nothing before the next attempt of a
  failed step. The answer to a card the level gate opened is handed as `%{"level_gate" => answer}`,
  and to a look's card (`purpose: :review`) as `%{"review" => answer}`, so the engine tells them
  from the step's own (`MishkaAutomation.Engine.Walk`). A card that kept a mark of what it showed
  (`handed`, `MishkaAutomation.Decisions.Card`) hands it back beside the answer, or beside the
  timeout, with no read of the card. A yes to a card that listed what the steps after it change
  (`lets`) carries their marks too, of those the person could let run on the step's own card
  (`MishkaAutomation.Engine.CoveredWrites.let_by/2`), and none when it was given in a chat, whose card does
  not say them. A card whose tools' server was removed
  (`MishkaAutomation.Wait :server_removed`) is handed as `%{"gone" => server}`. `MishkaAutomation.Run` (or `MishkaAutomation.Branch`) wakes on it, in this
  transaction. A budget wait that found room is handed as `%{"budget" => "room"}`, a wait for
  something missing (`purpose: :needs`) as `%{"need" => "met"}`, or `"late"` when its time came, and
  one for something outside the run (`purpose: :outside`) as the answer it was given.

  A person's card then gives its run back the time it waited, when the run does not count waiting
  (`MishkaAutomation.Run :spare_waiting`). A budget wait, one for something missing and one for
  something outside always do, so the run has at least the time left that it had when the wait
  began (`MishkaAutomation.Run :spare_held`). Waits
  of one run that overlap give the time back once.

  ## Telemetry

  `[:mishka_cms, :automation_wait, :ended]` once the signal is delivered, with `:site_id`,
  `:run_id`, `:step_id`, `:kind` and how it ended (`:state`: `:answered`, `:expired`, or
  `:cancelled` when its tools' server was removed);
  measurement `:waited_ms`.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.Engine.{CoveredWrites, Signals}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, wait ->
      emit(changeset, wait, context.actor)
    end)
  end

  # A level card, an alert's card, a hub call's, a share request's or a cap's card has no run to wake
  # (`MishkaAutomation.Resources.Changes.LevelAnswered`); a wait
  # `:expire` left open or closed (`MishkaAutomation.Resources.Changes.Expire`) wakes nothing.
  defp emit(_changeset, %{purpose: purpose} = wait, _person)
       when purpose in [:level, :alert, :hub, :share, :cap, :extension],
       do: {:ok, wait}

  defp emit(changeset, %{state: state} = wait, person) when state in [:answered, :expired],
    do: wake(changeset, wait, person)

  defp emit(changeset, %{state: :cancelled, decision: %{"gone" => _server}} = wait, person),
    do: wake(changeset, wait, person)

  defp emit(_changeset, wait, _person), do: {:ok, wait}

  defp wake(changeset, wait, person) do
    {signal, fields} =
      ended(wait, wait |> payload() |> with_lets(wait, person) |> with_vouched(wait))

    with :ok <- Ash.Signals.emit(changeset, Signals, signal, fields),
         :ok <- spare(wait) do
      report(wait)
      {:ok, wait}
    end
  end

  # The marks are the card's, never what an answer says of itself.
  defp with_lets(%{} = payload, %{kind: :decision, purpose: :step} = wait, person) do
    case payload do
      %{"answer" => "approved"} -> Map.put(payload, "lets", lets(wait, person))
      _no_yes -> Map.delete(payload, "lets")
    end
  end

  defp with_lets(payload, _wait, _person), do: payload

  # The card in a chat does not say these writes, so a yes given there lets none of them through.
  defp lets(%{answered_where: :chat}, _person), do: %{}
  defp lets(wait, person), do: CoveredWrites.let_by(wait, person)

  defp ended(%{branch_id: nil} = wait, payload),
    do:
      {:wait_ended,
       %{run_id: wait.run_id, step_id: wait.step_id, visit: wait.visit, payload: payload}}

  defp ended(wait, payload),
    do:
      {:branch_wait_ended,
       %{
         branch_id: wait.branch_id,
         step_id: wait.step_id,
         visit: wait.visit,
         payload: payload
       }}

  # A person's card that ended gives its run back the time it waited, when the run does not count
  # waiting (`MishkaAutomation.Run :spare_waiting`). After the wake, so the run is locked after the
  # branch, in the engine's lock order (ADR 0005). The engine's own adjustment, not the answerer's.
  defp spare(%{kind: :decision} = wait) do
    seconds = DateTime.diff(DateTime.utc_now(), wait.inserted_at, :second)

    with {:ok, run} <-
           Ash.get(MishkaAutomation.Run, wait.run_id,
             action: :engine_read,
             tenant: wait.site_id,
             authorize?: false
           ),
         {:ok, _run} <-
           run
           |> Ash.Changeset.for_update(:spare_waiting, %{seconds: max(seconds, 0)},
             tenant: wait.site_id,
             authorize?: false
           )
           |> Ash.update() do
      :ok
    end
  end

  # Several branches may wait so at once, so the limit is only ever moved forward to what
  # this wait's run had left, in one statement: no read, and no branch's write undoes another's.
  defp spare(%{purpose: purpose, run_left_ms: left} = wait)
       when purpose in [:budget, :needs, :outside] and is_integer(left) do
    deadline = DateTime.add(DateTime.utc_now(), left, :millisecond)

    MishkaAutomation.Run
    |> Ash.Query.filter(id == ^wait.run_id and deadline_at < ^deadline)
    |> Ash.bulk_update(:spare_held, %{deadline_at: deadline},
      tenant: wait.site_id,
      authorize?: false,
      strategy: :atomic,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  defp spare(_wait), do: :ok

  # The marks a yes vouches for are those its card named, never what an answer says of itself.
  defp with_vouched(payload, %{
         decision: %{"may_vouch" => true, "touched" => marks},
         answer: answer
       }) do
    case answer do
      %{"answer" => "approved", "vouch" => true} ->
        in_answer(payload, &Map.put(&1, "vouched", marks))

      _no_vouch ->
        in_answer(payload, &Map.delete(&1, "vouched"))
    end
  end

  defp with_vouched(payload, _wait), do: in_answer(payload, &Map.delete(&1, "vouched"))

  defp in_answer(%{"level_gate" => %{} = answer}, change), do: %{"level_gate" => change.(answer)}
  defp in_answer(%{"review" => %{} = answer}, change), do: %{"review" => change.(answer)}
  defp in_answer(%{} = answer, change), do: change.(answer)
  defp in_answer(none, _change), do: none

  defp payload(%{purpose: :retry}), do: nil
  defp payload(%{purpose: :needs, state: :expired}), do: %{"need" => "late"}
  defp payload(%{purpose: :outside, state: :expired}), do: %{"timeout" => true}

  defp payload(%{purpose: :level_gate} = wait),
    do: %{"level_gate" => payload(%{wait | purpose: :step})}

  defp payload(%{purpose: :review} = wait),
    do: %{"review" => payload(%{wait | purpose: :step})}

  defp payload(%{state: :cancelled, decision: %{"gone" => %{"server" => server}}}),
    do: %{"gone" => server}

  defp payload(%{state: :answered, answer: %{} = answer, decision: %{"handed" => mark}})
       when is_binary(mark),
       do: Map.put(answer, "handed", mark)

  defp payload(%{state: :expired, kind: :decision, decision: %{"handed" => mark}})
       when is_binary(mark),
       do: %{"timeout" => true, "handed" => mark}

  defp payload(%{state: :answered, answer: answer}), do: answer
  defp payload(%{state: :expired, kind: :decision}), do: %{"timeout" => true}
  defp payload(%{state: :expired, kind: :timer}), do: %{}
  defp payload(%{state: :expired, kind: :subflow}), do: %{"timeout" => true}

  defp report(wait) do
    :telemetry.execute(
      [:mishka_cms, :automation_wait, :ended],
      %{waited_ms: DateTime.diff(DateTime.utc_now(), wait.inserted_at, :millisecond)},
      %{
        site_id: wait.site_id,
        run_id: wait.run_id,
        step_id: wait.step_id,
        kind: wait.kind,
        state: wait.state
      }
    )
  end
end
