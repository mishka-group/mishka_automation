# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Subflow do
  @moduledoc """
  Runs another workflow of the site and waits for it to end: a "subflow". The run it starts (the
  child) begins at its main start with `input`, keeps this run as its parent
  (`MishkaAutomation.Run`'s `parent_run_id`, `started_by_kind: :workflow`) and acts as the person
  this run acts as, so it never does more than they may; a workflow they may not run, or one that
  is not live, fails the step with its sentence. The child counts toward the workflow's and the
  site's runs at once like any run, and waits its turn when they are full.

  `input` holds names and values; a value that is only `{{path}}` takes the value of the run at
  that path as it is, and `{{path}}` inside a longer text is written in, as a signal's data
  (`MishkaAutomation.StepType.Helpers.filled/2`).

  ## How it waits

  The step itself starts nothing (`repeat: :ours`: its effect is a row the engine writes once by
  the piece's key): it answers
  `{:ok, %{wait: %{subflow: %{workflow_id:, input:, depth:, touched:}}}}`, and the engine
  (`MishkaAutomation.Engine.Walk`, `MishkaAutomation.Engine.Subflow`) starts the child and opens a
  `MishkaAutomation.Wait` of kind `:subflow` that names it, in one transaction, under the piece's
  key: a job that runs again finds that wait and starts no second child. When the child ends,
  its `:run_ended` answers the wait (`MishkaAutomation.Wait :child_ended`, after commit), and the
  step is called again with how it ended:

    * `succeeded`: the child succeeded. Its output is the child's `run_id`, `workflow_id`,
      `state` and `steps` (each step's `outcome` and `output`), so a step after it reads
      `steps.<this step>.output.steps.<child step>.output`.
    * `failed`: the child failed or was stopped; `error` says why.

  The wait ends by this run's own time limit too: when it comes first the step fails. A child
  never outlives its parent: when this run ends (it is stopped, it fails, its time limit ran out,
  or it went on without the child), every child still going is stopped with the engine's
  `:cancel`, and so on down the chain (`MishkaAutomation.Resources.Actions.StopChildren`).

  A child that ends before this run's job has parked it finds no parked waiter to wake; the run
  then has the wait answered as it parks (`MishkaAutomation.Engine.Subflow.wake_ended/3`), and
  the wait is answered once whichever comes first. Each minute the trigger of
  `MishkaAutomation.Wait :child_ended` looks for a waiter that was left behind all the same.

  ## A chain of workflows

  A child is one deeper in its chain of workflows than its parent (`signal_depth`, counted with
  signals and CMS events alike, `MishkaAutomation.Engine.Origin`). A step whose child would pass
  the site's "Workflows that start each other" (`runs.event_depth`, `Origin.limit/1`) fails
  without starting it, so a workflow that runs itself stops.

  A sandbox run writes the step down and starts nothing (`effect: :undoable`).

  ## Telemetry

  `[:mishka_cms, :automation_subflow, :too_deep]` with `:site_id`, `:run_id`, `:workflow_id`,
  `:depth` and `:limit` when the chain's limit refused it.
  """

  use MishkaAutomation.StepType,
    key: "flow.subflow",
    label: "Run another workflow",
    summary:
      "Starts another workflow of the site, waits for it to end, and hands on what it did.",
    kind: :auto,
    effect: :undoable,
    repeat: :ours,
    waits: true,
    outcomes: ["succeeded", "failed"],
    failures: ["failed"],
    settings: MishkaAutomation.StepType.Subflow.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.StepType.Helpers

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "subworkflow, child workflow, call a workflow, reuse"

  @too_deep [:mishka_cms, :automation_subflow, :too_deep]

  defmodule Settings do
    @moduledoc "The workflow it runs and the input that run starts with."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :workflow_id, String.t(), enforce: true, derives: "sanitize(trim) validate(uuid)"

      dynamic_field :input, doc: "Names and values; {{path}} takes a value of the run."
    end
  end

  defmodule Output do
    @moduledoc "What a subflow step hands on: the run it started and how it ended."
    use GuardedStruct

    guardedstruct do
      field :run_id, String.t(), derives: "validate(string)", doc: "The run it started."

      field :workflow_id, String.t(),
        derives: "validate(string)",
        doc: "The workflow that run followed."

      field :state, String.t(),
        derives: "validate(enum=String[succeeded::failed::cancelled])",
        doc: "How that run ended: succeeded, failed or cancelled."

      field :error, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why it failed, when it did."

      field :steps, map(),
        derives: "validate(optional=[map])",
        doc: "Each of its steps by id, with its outcome and output."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The run it started and how it ended."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{workflow_id: gettext("Workflow it runs"), input: gettext("Input it starts with")}

  @impl MishkaAutomation.StepType
  @doc """
  Its Setup: the workflow, picked by name from the live workflows of the site the person may see
  (a search picker, for a site with many, on the rail's whole width so a long name reads on one
  line), then its input. The one the step has now (`context`'s `:held`) stays in the list when it
  starts nothing, by its name and why.
  """
  def setup_keys(context) do
    workflow = [
      name: :workflow_id,
      type: :select,
      mode: :search,
      options: context[:site_id] |> workflows(context[:actor]) |> with_held(context),
      label: gettext("Workflow it runs"),
      span: 2
    ]

    rest =
      Settings
      |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
      |> Enum.reject(&(&1[:name] == :workflow_id))

    [workflow | rest]
  end

  defp workflows(site_id, actor) when is_binary(site_id) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(state == :active and listed)
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.read(tenant: site_id, actor: actor)
    |> case do
      {:ok, workflows} -> Enum.map(workflows, &{&1.name, &1.id})
      {:error, _not_allowed} -> []
    end
  end

  defp workflows(_site_id, _actor), do: []

  defp with_held(options, %{held: %{"workflow_id" => id}, site_id: site_id} = context)
       when is_binary(id) and id != "" and is_binary(site_id) do
    case List.keymember?(options, id, 1) do
      true -> options
      false -> options ++ [{held(id, site_id, context[:actor]), id}]
    end
  end

  defp with_held(options, _context), do: options

  defp held(id, site_id, actor) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :name, :state])
    |> Ash.read_one(tenant: site_id, actor: actor)
    |> case do
      {:ok, %{state: :archived, name: name}} -> gettext("{$name} (Archived)", name: name)
      {:ok, %{state: :paused, name: name}} -> gettext("{$name} (Paused)", name: name)
      {:ok, %{state: :draft, name: name}} -> gettext("{$name} (Never published)", name: name)
      {:ok, %{name: name}} -> name
      _gone_or_not_theirs -> gettext("A workflow that is gone, or that you may not see")
    end
  end

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the workflow it would run and its input, filled from the run."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context),
    do: %{
      "workflow_id" => settings.workflow_id,
      "input" => Helpers.filled(settings.input, context[:data] || %{})
    }

  @impl MishkaAutomation.StepType
  @doc "An output like a real run's, so the steps after it read its fields in the sandbox."
  @spec sample(struct(), map()) :: map()
  def sample(settings, _context),
    do: %{
      "run_id" => nil,
      "workflow_id" => settings.workflow_id,
      "state" => "succeeded",
      "steps" => %{}
    }

  @impl MishkaAutomation.StepType
  def sandbox_warnings(_settings, _context),
    do: [gettext("The workflow it runs does not start in the sandbox. Try it on its own.")]

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(_params, %{resume: %{"child" => child}}), do: ended(child)

  def run(_params, %{resume: %{"timeout" => true}}),
    do:
      refused(
        gettext(
          "The workflow it runs did not end before the time limit; it is stopped when this run ends."
        )
      )

  def run(%{settings: settings, input: data}, context) do
    with {:ok, run} <- run_of(context[:run_id]),
         depth = run.signal_depth + 1,
         :ok <- deep_enough(run, settings.workflow_id, depth) do
      {:ok,
       %{
         wait: %{
           subflow: %{
             workflow_id: settings.workflow_id,
             input: Helpers.filled(settings.input, data),
             depth: depth,
             touched: context[:origin] |> Origin.from() |> Origin.touched()
           }
         }
       }}
    end
  end

  defp ended(%{"state" => "succeeded"} = child), do: {:ok, %{outcome: "succeeded", output: child}}
  defp ended(child), do: {:ok, %{outcome: "failed", output: child}}

  defp run_of(id) when is_binary(id) do
    case Ash.get(MishkaAutomation.Run, id, action: :read_any, authorize?: false) do
      {:ok, run} -> {:ok, run}
      {:error, _gone} -> refused(gettext("The run of this step is gone."))
    end
  end

  defp run_of(_id), do: refused(gettext("Another workflow is run only from a run."))

  defp deep_enough(run, workflow_id, depth) do
    limit = Origin.limit(run.site_id)

    case depth > limit do
      false ->
        :ok

      true ->
        :telemetry.execute(@too_deep, %{}, %{
          site_id: run.site_id,
          run_id: run.id,
          workflow_id: workflow_id,
          depth: depth,
          limit: limit
        })

        refused(
          plain(
            "default",
            gettext_noop(
              "The workflow was not run: it would be workflow {$depth} in a chain of workflows that start each other, and the site stops at {$limit}."
            ),
            depth: depth,
            limit: limit
          )
        )
    end
  end

  defp refused(message), do: {:error, %{message: message, retryable: false}}
end
