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
  its turn (`held`) when its workflow or the site has no free slot (`Fire.hold/1`), as a
  trigger's run does. The child's own checks (`MishkaAutomation.Engine.BeforeStart`) and input
  shape still hold; their sentence fails the step.

  ## Telemetry

  `[:mishka_cms, :automation_subflow, :started]` once a child started, with `:site_id`,
  `:run_id` (the parent), `:child_run_id`, `:workflow_id`, `:depth` and `:held` (whether it waits
  its turn).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Actions.Fire

  @started [:mishka_cms, :automation_subflow, :started]

  @doc "The event sent once a child run started."
  @spec started_event() :: [atom()]
  def started_event, do: @started

  @doc """
  Starts the child `asked` names (`%{workflow_id:, input:, depth:}`) for the cursor `state`, and
  opens its wait with `open` (handed the wait's attributes), in one transaction. Answers the wait,
  or `{:error, sentence}` when the child could not start; then nothing is written.
  """
  @spec start(map(), map(), (map() -> struct())) :: struct() | {:error, String.t()}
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
  defp refused({:error, error}), do: {:error, sentence(error)}
  defp refused(wait), do: wait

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

  defp opened({:ok, child}, open), do: open.(%{kind: :subflow, child_run_id: child.id})
  defp opened(error, _open), do: error

  defp acting(nil),
    do: {:error, gettext("This run acts as nobody, so it runs no other workflow.")}

  defp acting(actor), do: {:ok, actor}

  defp workflow(id, actor, site_id) do
    case MishkaAutomation.get_workflow(id, actor: actor, tenant: site_id) do
      {:ok, workflow} ->
        {:ok, workflow}

      {:error, _not_yours} ->
        {:error, gettext("The workflow it runs is not one this run may run.")}
    end
  end

  defp label(%{number: number}) when is_integer(number),
    do: gettext("Run #%{number}", number: number)

  defp label(_run), do: gettext("Another run")

  defp sentence(message) when is_binary(message), do: message
  defp sentence(%{errors: [_ | _] = errors}), do: Enum.map_join(errors, " ", &said/1)
  defp sentence(error) when is_exception(error), do: Exception.message(error)
  defp sentence(_error), do: gettext("The workflow it runs could not start.")

  defp said(%{message: message}) when is_binary(message), do: message
  defp said(error), do: Exception.message(error)
end
