# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartFrom do
  @moduledoc """
  `MishkaAutomation.Run :start_from`, "Run again from this step" (#57): the run `run_id` names
  must have failed. The new run takes its workflow, input, sandbox and start (`start_key`), and keeps what its steps
  before the failed one answered (`data.steps`), so the later steps read them as before. It
  remembers the run it came from (`restarted_from_id`) and the step it begins at
  (`from_step_id`); `MishkaAutomation.Resources.Changes.StartRun` then pins it and checks the
  start as for any run.

  Once written, in the same transaction and before its job can run: each kept step gets a step
  run in state `kept` with its old output (`MishkaAutomation.StepRun :keep`) and the journal line
  "{step}: kept from the run before", then the run is moved to begin at the failed step
  (`MishkaAutomation.Engine.Advance.resume_at/3`: "Started again from {step}", not a round of the
  loop cap).

  ## Telemetry

    * `[:mishka_cms, :automation_run, :restarted]` once the run is made, with the measurement
      `:kept` (how many steps were kept) and the metadata `:site_id`, `:run_id`, `:from_run_id`
      and `:step_id`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Advance
  alias MishkaAutomation.Engine.EndedOn
  alias MishkaAutomation.Engine.Journal
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.StepRun

  @restarted [:mishka_cms, :automation_run, :restarted]
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of a run started again, see the moduledoc."
  @spec restarted_event() :: [atom()]
  def restarted_event, do: @restarted

  @impl true
  def change(changeset, _opts, context) do
    id = Changeset.get_argument(changeset, :run_id)

    case failed_run(id, changeset.tenant, context.actor) do
      {:ok, old, kept} -> from(changeset, old, kept, context.actor)
      {:error, message} -> Changeset.add_error(changeset, field: :run_id, message: message)
    end
  end

  defp failed_run(id, tenant, actor) do
    opts = [actor: actor, tenant: tenant]

    with {:ok, %{state: :failed, current_step_id: step_id} = old} when is_binary(step_id) <-
           MishkaAutomation.get_run(id, opts),
         {:ok, kept} <- kept(old, opts) do
      {:ok, old, kept}
    else
      {:ok, _not_failed} ->
        {:error, gettext("Only a failed run can start again from the step it failed at.")}

      {:error, _error} ->
        {:error, gettext("This run is not one you may start again.")}
    end
  end

  # The step runs a new run keeps: the last good answer of each step before the failed one, in
  # the order they ran; a group's own branches are its gate's.
  defp kept(old, opts) do
    StepRun
    |> Ash.Query.filter(
      run_id == ^old.id and is_nil(branch_id) and state in [:succeeded, :kept] and
        step_id != ^old.current_step_id
    )
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read(opts)
    |> case do
      {:ok, rows} -> {:ok, rows |> Enum.reverse() |> Enum.uniq_by(& &1.step_id) |> Enum.reverse()}
      error -> error
    end
  end

  defp from(changeset, old, kept, actor) do
    ids = Enum.map(kept, & &1.step_id)
    data = old.data || %{}

    new_data =
      Map.merge(EndedOn.kept(data, ids), %{
        "steps" => Map.take(data["steps"] || %{}, ids),
        "visits" => Map.take(data["visits"] || %{}, ids)
      })
      |> Words.begun(data["touched"]["input"] || [])

    changeset
    |> Changeset.force_change_attributes(%{
      workflow_id: old.workflow_id,
      input: old.input,
      sandbox: old.sandbox,
      start_key: old.start_key,
      data: new_data,
      restarted_from_id: old.id,
      from_step_id: old.current_step_id
    })
    |> Changeset.after_action(fn _changeset, run -> keep(run, kept, old, actor) end)
  end

  defp keep(run, kept, old, actor) do
    names = names(old, actor)

    with :ok <- keep_rows(run, kept, names, actor),
         {:ok, moved} <- Advance.resume_at(run, old.current_step_id, actor: actor) do
      :telemetry.execute(@restarted, %{kept: length(kept)}, %{
        site_id: run.site_id,
        run_id: run.id,
        from_run_id: old.id,
        step_id: old.current_step_id
      })

      {:ok, moved}
    end
  end

  defp names(old, actor) do
    case Advance.definition(old, actor: actor, tenant: old.site_id) do
      {:ok, definition} ->
        Map.new(
          MishkaAutomation.Workflow.Definition.dump(definition)["steps"],
          &{&1["id"], &1["name"]}
        )

      {:error, _message} ->
        %{}
    end
  end

  defp keep_rows(run, kept, names, actor) do
    Enum.reduce_while(kept, :ok, fn old_row, :ok ->
      case keep_row(run, old_row, names[old_row.step_id] || old_row.step_id, actor) do
        :ok -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp keep_row(run, old_row, name, actor) do
    attributes = %{
      run_id: run.id,
      step_id: old_row.step_id,
      type: old_row.type,
      visit: old_row.visit,
      key: "#{run.id}:#{old_row.step_id}:#{old_row.visit}",
      execution_id: "kept:#{run.id}:#{old_row.step_id}",
      outcome: old_row.outcome,
      output: old_row.output,
      input: old_row.input,
      touched: old_row.touched,
      run_ms: old_row.run_ms,
      finished_at: old_row.finished_at
    }

    with {:ok, row} <-
           StepRun
           |> Changeset.for_create(:keep, attributes,
             actor: actor,
             tenant: run.site_id,
             context: @engine
           )
           |> Ash.create(),
         {:ok, _line} <-
           Journal.write(run, "step_kept",
             step_run: row,
             message:
               plain("default", gettext_noop("{$step}: kept from the run before"), step: name),
             meta: %{"from_run_id" => old_row.run_id}
           ) do
      :ok
    end
  end
end
