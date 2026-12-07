# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.Try do
  @moduledoc """
  "Try it", step 4 of the Templates page's setup (#34): one sandbox run of what the template
  makes, then the workflow.

  A sandbox run needs its workflow, so `start/4` makes the draft first as a try
  (`:create_from_template` with `try: true`, or `:master_create_from_template` on the site of
  `opts`' tenant for a master on All sites), or saves the new answers into the try it made
  before, and starts one sandbox run of it with the template's sample input
  (`MishkaAutomation.Engine.Sandbox`: reads are real, outside actions are only written down, a
  person's step is answered by the sandbox). `create/2` keeps the try ("Create the workflow"),
  `drop/2` removes one the person left for another template.

  `steps/3` reads what the run did, one query for its step runs, as the words of the panel: each
  of the template's steps is `:waits`, `:running`, `:done`, `:written` (an outside action written
  down, not done), `:answered` (a person's step answered by the sandbox), `:failed` (with its
  error) or `:skipped` (the run ended without it).

  ## Telemetry

    * `[:mishka_cms, :automation_template, :tried]` when a try starts, with the metadata
      `:template`, `:workflow_id` and `:run_id`;
    * `[:mishka_cms, :automation_template, :created]` when a try is kept, with `:template` and
      `:workflow_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Run, Scope, StepRun, Workflow}
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Page.Entry

  @tried [:mishka_cms, :automation_template, :tried]
  @created [:mishka_cms, :automation_template, :created]

  @doc "The telemetry events of a try started and of a workflow created, see the moduledoc."
  @spec events() :: %{tried: [atom()], created: [atom()]}
  def events, do: %{tried: @tried, created: @created}

  @doc """
  Starts one sandbox run of `entry` with `answers` (as a form posts them), as `opts`' actor on its
  tenant. `workflow` is the try made before, or nil; its draft is saved again with the answers. A
  run that cannot start (a draft that does not build yet) still leaves the try, so the person
  can create the draft and fix it in the builder: `{:error, workflow, error}`.
  """
  @spec start(Entry.t(), map(), Workflow.t() | nil, keyword()) ::
          {:ok, Workflow.t(), Run.t()} | {:error, Workflow.t() | nil, term()}
  def start(entry, answers, workflow, opts) do
    case tried(entry, answers, workflow, opts) do
      {:ok, workflow} -> run(entry, workflow, opts)
      {:error, error} -> {:error, workflow, error}
    end
  end

  defp run(entry, workflow, opts) do
    case Scope.create(
           Run,
           :start,
           %{workflow_id: workflow.id, sandbox: true, input: entry.sample_input},
           opts[:actor],
           workflow.site_id
         ) do
      {:ok, run} ->
        :telemetry.execute(@tried, %{}, %{
          template: entry.key,
          workflow_id: workflow.id,
          run_id: run.id
        })

        {:ok, workflow, run}

      {:error, error} ->
        {:error, workflow, error}
    end
  end

  defp tried(entry, answers, nil, opts) do
    input = %{answers: answers, try: true}

    case Keyword.fetch!(opts, :actor) do
      %{site_id: nil} = actor ->
        site_input = Map.put(input, :site_id, Keyword.fetch!(opts, :tenant))
        MishkaAutomation.master_create_from_template(entry.key, site_input, actor: actor)

      _site_person ->
        MishkaAutomation.create_from_template(entry.key, input, opts)
    end
  end

  defp tried(entry, answers, %Workflow{} = workflow, opts) do
    with {:ok, built} <- Template.answers(entry, answers) do
      draft = entry |> Template.draft(built) |> Map.put("meta", workflow.draft["meta"])

      Scope.update(
        workflow,
        :save_draft,
        %{draft: Map.merge(workflow.draft, draft)},
        opts[:actor]
      )
    end
  end

  @doc "Keeps the try `workflow`: the workflow is created."
  @spec create(Workflow.t(), keyword()) :: {:ok, Workflow.t()} | {:error, term()}
  def create(workflow, opts) do
    with {:ok, kept} <- Scope.update(workflow, :keep_template, opts[:actor]) do
      :telemetry.execute(@created, %{}, %{template: kept.template_key, workflow_id: kept.id})
      {:ok, kept}
    end
  end

  @doc "Drops the try `workflow` and its runs; one already kept, or none, stays."
  @spec drop(Workflow.t() | nil, keyword()) :: :ok
  def drop(%Workflow{template_try: true} = workflow, opts) do
    _dropped = Scope.destroy(workflow, :drop_template_try, opts[:actor])
    :ok
  end

  def drop(_workflow, _opts), do: :ok

  @doc """
  What each of `entry`'s steps did in the run `run` (`%{state:, ...}`): `%{id:, name:, kind:,
  status:, error:}` in the template's order.
  """
  @spec steps(Entry.t(), Run.t() | nil, keyword()) :: [map()]
  def steps(entry, nil, _opts),
    do: Enum.map(entry.steps, &Map.merge(&1, %{status: :waits, error: nil}))

  def steps(entry, run, opts) do
    runs =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.Query.select([:step_id, :state, :recorded, :output, :error, :type])
      |> Ash.read!(opts)
      |> Enum.group_by(& &1.step_id)

    ended? = run.state in [:succeeded, :failed, :cancelled]

    Enum.map(entry.steps, fn step ->
      latest = runs |> Map.get(step.id, []) |> List.last()
      Map.merge(step, status(latest, step, ended?))
    end)
  end

  defp status(nil, _step, true), do: %{status: :skipped, error: nil}
  defp status(nil, _step, false), do: %{status: :waits, error: nil}

  defp status(%{state: state}, _step, _ended) when state in [:running, :waiting],
    do: %{status: :running, error: nil}

  defp status(%{state: :failed, error: error}, _step, _ended),
    do: %{status: :failed, error: error || gettext("The step failed.")}

  defp status(%{output: %{"answered_by" => "sandbox"}}, _step, _ended),
    do: %{status: :answered, error: nil}

  defp status(%{recorded: true}, _step, _ended), do: %{status: :written, error: nil}
  defp status(%{state: :skipped}, _step, _ended), do: %{status: :skipped, error: nil}
  defp status(_step_run, _step, _ended), do: %{status: :done, error: nil}

  @doc "Whether `run` has ended, and how: `:none` (not started), `:running`, `:ok` or `:failed`."
  @spec outcome(Run.t() | nil) :: :none | :running | :ok | :failed
  def outcome(nil), do: :none
  def outcome(%{state: :succeeded}), do: :ok
  def outcome(%{state: state}) when state in [:failed, :cancelled], do: :failed
  def outcome(_run), do: :running
end
