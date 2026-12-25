# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Subflow do
  @moduledoc """
  Starts the run a "Run another workflow" step asks for (`MishkaAutomation.StepType.Subflow`), the
  child, and opens the wait of kind `:subflow` that names it, in one transaction under the site's
  start lock (`MishkaAutomation.Resources.Actions.Fire.locked/2`): both are written, or neither,
  so a job that runs again after a crash finds the wait by its key
  (`MishkaAutomation.Engine.Walk`) and never starts a second child.

  The child is started with `MishkaAutomation.start_run` as the person the parent run acts as,
  so their roles hold for it; the workflow must be one they may run and live. It says the parent
  started it (`started_by_kind: :workflow`, `started_by_label` "Run #12"), keeps it
  (`parent_run_id`) and its place in the chain (`signal_depth`, the step's `depth`), and waits
  its turn (`held`) when its workflow or the site has no free slot, or something it needs is missing (`Fire.hold/2`), as a
  trigger's run does. The child's own checks (`MishkaAutomation.Engine.BeforeStart`) and input
  shape still hold; their sentence fails the step.

  ## Telemetry

  `[:mishka_cms, :automation_subflow, :started]` once a child started, with `:site_id`,
  `:run_id` (the parent), `:child_run_id`, `:workflow_id`, `:depth` and `:held` (whether it waits
  its turn).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  require Logger

  alias Ash.Error.Changes.StaleRecord
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Resources.Actions.Fire

  @started [:mishka_cms, :automation_subflow, :started]

  @doc "The event sent once a child run started."
  @spec started_event() :: [atom()]
  def started_event, do: @started

  @doc """
  Starts the child `asked` names (`%{workflow_id:, input:, depth:}`) for the cursor `state`, and
  opens its wait with `open` (handed the wait's attributes), in one transaction. Answers the wait,
  `{:error, sentence}` when the child could not start, or `:over` when `open` says that the run that
  asks has ended; then nothing is written.
  """
  @spec start(map(), map(), (map() -> struct() | :over)) ::
          struct() | :over | {:error, String.t()}
  def start(state, %{workflow_id: workflow_id} = asked, open) do
    run = state.run

    with {:ok, actor} <- acting(Map.get(state, :run_actor)),
         {:ok, workflow} <- workflow(workflow_id, actor, run.site_id) do
      workflow
      |> Fire.locked(fn -> workflow |> start_child(asked, run, actor) |> opened(open) end)
      |> refused()
    end
  end

  # A child its own checks refused rolls the start lock's transaction back with their error.
  defp refused({:error, %StaleRecord{}}), do: :over
  defp refused({:error, error}), do: {:error, sentence(error)}
  defp refused(wait), do: wait

  @doc """
  Answers the open `:subflow` waits of the run `run_id` (or of its branch `branch_id`) whose child
  has already ended, in the transaction that parks that waiter. A child that ends while its parent's job
  still walks finds no parked waiter (`MishkaAutomation.Wait :open_of_child` takes only a parked
  one), so its `:run_ended` answers nothing; the waiter answers it here instead. Either way the
  wait is answered once: `:child_ended` updates only an open wait, so the second of two answers at
  once finds it answered and wakes nothing. One read, by the run's index, only when the waiter
  parks, and one of the child for a waiter that has one. The child's row is held until the waiter
  has parked, so a child about to end either ended before and is seen here, or ends after and finds its
  waiter parked.
  """
  @spec wake_ended(String.t(), String.t(), String.t() | nil) :: :ok
  def wake_ended(site_id, run_id, branch_id) do
    MishkaAutomation.Wait
    |> Ash.Query.filter(
      run_id == ^run_id and kind == :subflow and state == :open and not is_nil(child_run_id)
    )
    |> of_branch(branch_id)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.filter(&child_ended?/1)
    |> Enum.each(fn wait ->
      wait
      |> Ash.Changeset.for_update(:child_ended, %{}, tenant: site_id, authorize?: false)
      |> Ash.update()
      |> answered(wait)
    end)
  end

  defp child_ended?(%{child_run_id: id, site_id: site_id}) do
    MishkaAutomation.Run
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock("FOR SHARE")
    |> Ash.read_one!(action: :engine_read, tenant: site_id, authorize?: false)
    |> case do
      %{state: state} -> state in [:succeeded, :failed, :cancelled]
      nil -> false
    end
  end

  # The child's own `:run_ended` may answer it in the same instant; the later answer finds the
  # wait answered (a stale record) and wakes nothing, which is how it should end.
  defp answered({:ok, _wait}, _was), do: :ok

  defp answered({:error, %Ash.Error.Invalid{errors: errors}} = error, wait) do
    case Enum.all?(errors, &match?(%Ash.Error.Changes.StaleRecord{}, &1)) do
      true -> :ok
      false -> unanswered(error, wait)
    end
  end

  defp answered(error, wait), do: unanswered(error, wait)

  defp unanswered({:error, error}, wait) do
    Logger.warning(
      "Automation could not answer the wait #{wait.id} of the run #{wait.run_id} for its ended child: " <>
        Exception.message(error)
    )
  end

  defp of_branch(query, nil), do: Ash.Query.filter(query, is_nil(branch_id))
  defp of_branch(query, branch_id), do: Ash.Query.filter(query, branch_id == ^branch_id)

  defp start_child(workflow, asked, run, actor) do
    %{workflow_id: workflow.id, input: asked.input}
    |> MishkaAutomation.start_run(
      actor: actor,
      tenant: run.site_id,
      context: %{
        automation_trigger: %{
          started_by: :workflow,
          label: label(run),
          hold: Fire.hold(workflow),
          signal_depth: asked.depth,
          parent_run_id: run.id
        }
      }
    )
    |> case do
      {:ok, child} ->
        :telemetry.execute(@started, %{}, %{
          site_id: run.site_id,
          run_id: run.id,
          child_run_id: child.id,
          workflow_id: workflow.id,
          depth: asked.depth,
          held: child.state == :held
        })

        {:ok, child}

      {:error, error} ->
        {:error, sentence(error)}
    end
  end

  defp opened({:ok, child}, open) do
    with :over <- open.(%{kind: :subflow, child_run_id: child.id}),
         do: {:error, StaleRecord.exception(resource: MishkaAutomation.Wait)}
  end

  defp opened(error, _open), do: error

  defp acting(nil),
    do: {:error, gettext("This run acts as nobody, so it runs no other workflow.")}

  defp acting(actor), do: {:ok, actor}

  defp workflow(id, actor, site_id) do
    case MishkaAutomation.get_workflow(id, actor: actor, tenant: site_id, load: [:live_needs]) do
      {:ok, workflow} ->
        {:ok, workflow}

      {:error, _not_yours} ->
        {:error, gettext("The workflow it runs is not one this run may run.")}
    end
  end

  defp label(%{number: number}) when is_integer(number),
    do: plain("default", gettext_noop("Run \#{$number}"), number: number)

  defp label(_run), do: gettext("Another run")

  defp sentence(message) when is_binary(message), do: message
  defp sentence(%{errors: [_ | _] = errors}), do: Enum.map_join(errors, " ", &said/1)
  defp sentence(error) when is_exception(error), do: said(error)
  defp sentence(_error), do: gettext("The workflow it runs could not start.")

  defp said(%{message: message}) when is_binary(message), do: message
  defp said(error), do: Raised.sentence(error, "the start of a step's workflow")
end
