# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Runner do
  @moduledoc """
  What the site's server runner has to do with the checks (#24, #71): the rounds it is handed with a
  poll of its door, the bytes of one round, and what it says of it
  (`MishkaAutomationWeb.Coding.RunnerController`). Any other machine gets none of the three: an agent
  never checks its own work.

  A round goes out signed, for this machine only. When the answer was lost on its way, or the runner
  was started anew without it, a later poll does not name the round, and it is sent again with a
  new number, #{3} times at most. A round the site closed meanwhile is stopped by an order.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Coding, CodingMachine, CodingSubmit, Plugins}
  alias MishkaAutomation.Coding.{Check, Checks, Envelope, Repositories, Workspace}
  alias MishkaAutomation.Coding.Checks.{Outcome, Told, Work}
  alias MishkaAutomation.Coding.Machines.{Code, Hello}

  @most_sent 3
  @grace_seconds 150
  @start_seconds 120
  @minutes 60
  @read 50

  @typedoc "What a poll of the runner's door is answered with."
  @type todo :: %{work: [%{body: String.t(), signature: String.t()}], orders: [map()]}

  @doc "The rounds `machine` starts now and those it stops, for what it says it does. One query, and more only for a round that starts."
  @spec todo(CodingMachine.t(), Hello.t()) :: todo()
  def todo(%{kind: :server} = machine, hello) do
    rounds = rounds(machine)

    %{work: work(machine, hello, rounds), orders: orders(hello.checks, rounds)}
  end

  def todo(_machine, _hello), do: %{work: [], orders: []}

  defp rounds(machine) do
    CodingSubmit
    |> Ash.Query.filter(state == :queued or (state == :checking and checker_id == ^machine.id))
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.limit(@read)
    |> Ash.Query.load(:task)
    |> Ash.read!(tenant: machine.site_id, authorize?: false)
  end

  ## Orders

  defp orders(running, rounds) do
    for one <- running, not Enum.any?(rounds, &(&1.state == :checking and same?(&1, one))) do
      %{
        order: "stop",
        task: one.task,
        attempt: one.attempt,
        round: one.round,
        why: gettext("The site does not wait for these checks any more.")
      }
    end
  end

  defp same?(submit, one),
    do: submit.task_id == one.task and submit.attempt == one.attempt and submit.round == one.round

  ## Work

  defp work(%{paused_at: %DateTime{}}, _hello, _rounds), do: []

  defp work(machine, hello, rounds) do
    free = machine.at_once - length(hello.sessions) - length(hello.checks)

    rounds
    |> Enum.filter(&starts?(&1, hello.checks))
    |> Enum.take(max(free, 0))
    |> Enum.flat_map(&sent(&1, machine, hello))
  end

  defp starts?(%{state: :queued}, _running), do: true

  defp starts?(submit, running) do
    DateTime.diff(DateTime.utc_now(), submit.sent_at, :second) > @grace_seconds and
      not Enum.any?(running, &same?(submit, &1))
  end

  defp sent(%{sent: @most_sent} = submit, _machine, _hello) do
    nothing(submit, gettext("The server runner lost it {$times} times.", times: @most_sent))
  end

  defp sent(submit, machine, hello) do
    with {:ok, box} <- box(submit.task, hello.boxes),
         {:ok, _task, place} <- Repositories.place(submit.task),
         {:ok, work} <- built(submit, machine, box, place),
         # Two polls at one moment: the first one sends it.
         {:ok, _submit} <- Checks.send_out(submit, machine, box) do
      {_public, private} = Code.signing_pair(machine.key_hash)
      [Envelope.seal(work, private)]
    else
      {:error, sentence} when is_binary(sentence) -> nothing(submit, sentence)
      {:error, _sent_or_closed} -> []
    end
  end

  defp nothing(submit, why) do
    Outcome.over(submit, %{state: :no_result, why: why})
    []
  end

  # Work of somebody nobody vouches for runs only in a strict sandbox, and no work gets another box
  # than the one it names.
  defp box(task, boxes) do
    known = Plugins.infos(:coding_boxes)

    wanted =
      case task.outside do
        true -> for %{key: key, module: module} <- known, module.info().strict?, do: key
        false -> [Coding.settings(task.site_id).box]
      end

    case Enum.find(wanted, &(&1 in boxes)) do
      nil ->
        names = for %{key: key, label: label} <- known, key in wanted, do: label

        {:error,
         gettext("The server runner has no sandbox of the kind this task needs: {$names}.",
           names: Enum.join(names, ", ")
         )}

      box ->
        {:ok, box}
    end
  end

  defp built(submit, machine, box, place) do
    wanted = Enum.filter(Checks.all(), &(&1.key in submit.wanted))

    with {:ok, checks} <- lined(wanted, submit.task),
         do: built(submit, machine, box, place, checks)
  end

  defp lined(checks, task) do
    Enum.reduce_while(Enum.reverse(checks), {:ok, []}, fn check, {:ok, lined} ->
      case Check.with_options(check, Checks.options(task, check)) do
        {:ok, check} -> {:cont, {:ok, [check | lined]}}
        {:error, sentence} -> {:halt, {:error, sentence}}
      end
    end)
  end

  defp built(submit, machine, box, place, checks) do
    %{
      machine: machine.id,
      task: submit.task_id,
      attempt: submit.attempt,
      round: submit.round,
      box: box,
      repository: place.url,
      base: submit.base,
      patch: %{sha256: submit.sha256, bytes: submit.bytes},
      setup: checks |> Enum.flat_map(& &1.setup) |> Enum.uniq(),
      checks: Enum.map(checks, &Map.take(&1, [:key, :run, :needs, :seconds])),
      first: Enum.find_value(checks, &(&1.proves? && &1.key)),
      minutes: @minutes,
      hosts: Workspace.hosts(submit.site_id),
      number: 16 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower),
      ends: System.os_time(:second) + @start_seconds
    }
    |> Work.builder()
    |> case do
      {:ok, work} -> {:ok, work}
      {:error, _shape} -> {:error, gettext("None of its checks is on this site any more.")}
    end
  end

  ## The bytes, and what it says

  @doc "What was handed in for the round `asks` names, for the machine that checks it."
  @spec patch(CodingMachine.t(), map()) :: {:ok, binary()} | :none
  def patch(machine, asks) do
    with %CodingSubmit{} = submit <- mine(machine, asks),
         patch when is_binary(patch) <- Checks.patch(submit, nil) do
      {:ok, patch}
    else
      _gone -> :none
    end
  end

  @doc "Keeps what `machine` says of a round, and answers its orders: to stop, when nobody waits for it."
  @spec checked(CodingMachine.t(), Told.t()) :: [map()]
  def checked(machine, told) do
    case mine(machine, told) do
      nil -> if told.ended, do: [], else: orders([told], [])
      submit -> kept(submit, told)
    end
  end

  defp kept(submit, told) do
    case Outcome.keep(submit, told) do
      {:ok, _submit} -> []
      {:error, _closed} -> orders([told], [])
    end
  end

  defp mine(%{kind: :server} = machine, %{task: task, attempt: attempt, round: round}) do
    CodingSubmit
    |> Ash.Query.filter(
      task_id == ^task and attempt == ^attempt and round == ^round and state == :checking and
        checker_id == ^machine.id
    )
    |> Ash.Query.load(:task)
    |> Ash.read_one!(tenant: machine.site_id, authorize?: false)
  end

  defp mine(_machine, _asks), do: nil
end
