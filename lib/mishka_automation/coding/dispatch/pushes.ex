# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.Pushes do
  @moduledoc """
  The push of a branch by the runner of the machine that did the work (#24, ADR 0077).

  A person said yes to the pull request, so the task is `:opening` (`MishkaAutomation.Coding.Opening`). The
  machine that has it gets the order `push` with signed work (`MishkaAutomation.Coding.Push`): the round whose
  checks passed and the tree they ran on. It goes out when

    * the owner of the machine named the repository in the settings of its runner (`pushes` of
      `MishkaAutomation.Coding.Machines.Hello`), which the runner looks at as well;
    * the machine is a person's own: the server runner runs the checks of any code, so it holds no git login;
    * the work does not come from outside: a person pushes that.

  It is sent until the runner names it as done or says why it could not, and a person may ask for it again.
  Whatever the machine says, the pull request opens only when the code host shows that tree on the branch.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Coding, CodingMachine, CodingSubmit, CodingTask}
  alias MishkaAutomation.Coding.{Checks, Clean, Envelope, Order, Push, Repositories, Tasks}
  alias MishkaAutomation.Coding.Machines.{Code, Hello}
  alias MishkaAutomation.Engine.Outside

  @start_seconds 120

  @doc "The pushes `machine` is ordered now, of the `tasks` read for its poll. A few queries for each that is due, none else."
  @spec orders(CodingMachine.t(), Hello.t(), [CodingTask.t()]) :: [map()]
  def orders(%{kind: :runner, paused_at: nil} = machine, hello, tasks) do
    for %{state: :opening, outside: false, push: nil} = task <- tasks,
        task.machine_id == machine.id,
        order <- order(task, machine, hello),
        do: order
  end

  def orders(_another_kind_or_paused, _hello, _tasks), do: []

  defp order(task, machine, hello) do
    id = "push-#{task.id}-#{DateTime.to_unix(task.push_at || task.asked_at, :microsecond)}"

    if id in hello.done do
      # The step looks at the branch itself, so nothing is believed here.
      Tasks.act(task, :push_told, %{push: :done})
      Outside.done(task.site_id, task.id)
      []
    else
      with %{state: :passed} = submit <- Checks.last(task),
           {:ok, _task, %{url: url}} <- Repositories.place(task),
           true <- may?(machine, url),
           {:ok, work} <- work(task, submit, machine, url),
           do: [sent(id, submit, work, machine)],
           else: (_not_now -> [])
    end
  end

  defp work(task, submit, machine, url) do
    Push.builder(%{
      machine: machine.id,
      task: task.id,
      attempt: submit.attempt,
      round: submit.round,
      repository: url,
      base: submit.base,
      branch: task.branch,
      patch: %{sha256: submit.sha256, bytes: submit.bytes},
      tree: submit.tree,
      box: Coding.settings(task.site_id).box,
      number: 16 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower),
      ends: System.os_time(:second) + @start_seconds
    })
  end

  defp sent(id, submit, work, machine) do
    {_public, private} = Code.signing_pair(machine.key_hash)

    {:ok, order} =
      Order.builder(%{
        id: id,
        order: "push",
        task: submit.task_id,
        attempt: submit.attempt,
        round: submit.round,
        work: Envelope.seal(work, private)
      })

    Order.sent(order)
  end

  @doc """
  Whether the owner of `machine` lets it push to the repository at `url`.

      iex> alias MishkaAutomation.Coding.Dispatch.Pushes
      iex> machine = %{pushes: ["https://github.com/Acme/shop"]}
      iex> {Pushes.may?(machine, "https://github.com/acme/shop.git"), Pushes.may?(machine, "https://github.com/acme/shop-2")}
      {true, false}
  """
  @spec may?(%{:pushes => [String.t()], optional(atom()) => term()}, String.t()) :: boolean()
  def may?(%{pushes: pushes}, url), do: plain(url) in Enum.map(pushes, &plain/1)

  defp plain(url),
    do: url |> String.downcase() |> String.trim_trailing("/") |> String.trim_trailing(".git")

  @doc """
  Who pushes the branch of `task`, which is `:opening`, with its machine loaded, to `address`
  (`MishkaAutomation.Coding.Opening.address/1`): its `:agent`, its `:runner`, or a `:person`, since the work came
  from outside, the server runner did it, or (`:not_named`) the machine may not push there.
  """
  @spec by(CodingTask.t(), {:ok, String.t()} | {:error, String.t()}) ::
          :agent | :runner | :not_named | :person
  def by(%{outside: true}, _address), do: :person
  def by(%{machine: %{kind: :server}}, _address), do: :person

  def by(%{machine: %{kind: :runner} = machine}, {:ok, url}),
    do: if(may?(machine, url), do: :runner, else: :not_named)

  def by(_agent_pulls, _address), do: :agent

  ## The bytes, and what it says

  @doc "What was handed in for the round `asks` names, for the machine that is to push it."
  @spec patch(CodingMachine.t(), map()) :: {:ok, binary()} | :none
  def patch(machine, asks) do
    with %{} = task <- due(machine, asks),
         %CodingSubmit{state: :passed, attempt: attempt, round: round} = submit <-
           Checks.last(task),
         true <- {attempt, round} == {asks.attempt, asks.round},
         patch when is_binary(patch) <- Checks.patch(submit, nil) do
      {:ok, patch}
    else
      _not_its_own -> :none
    end
  end

  @doc "Keeps why `machine` could not push. The branch is a person's then, or theirs who presses again."
  @spec told(CodingMachine.t(), Push.Told.t()) :: :ok
  def told(machine, told) do
    with %{} = task <- due(machine, told) do
      why = told.why |> Clean.text() |> String.slice(0, 300)
      Tasks.act(task, :push_told, %{push: :failed, push_why: why})
    end

    :ok
  end

  defp due(%{kind: :runner} = machine, %{task: id}) do
    CodingTask
    |> Ash.Query.filter(
      id == ^id and machine_id == ^machine.id and state == :opening and not outside and
        is_nil(push)
    )
    |> Ash.read_one!(tenant: machine.site_id, authorize?: false)
  end

  defp due(_another_kind, _asks), do: nil
end
