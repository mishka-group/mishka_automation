# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Workflow do
  @moduledoc """
  What the suite of a workflow with an AI step tests (`workflow.steps`, a
  `MishkaAutomation.Evals.Subject`, #330): the workflow, from its start to its end, tried safely on each
  example (`MishkaAutomation.Evals.Trial`). Its steps with a model run for real, a step that would change
  something is written down and put to its own action, and nothing is sent, saved or started. Each
  workflow that holds an AI step has one (`step_types/0`), read by whoever sees the workflow and changed
  by whoever edits it.

  An example's input is `%{"start" => …}`, what the workflow is started with, and, when it needs them,
  `"start_key"` (which of its starts) and `"given"`, the answers of steps it does not run:
  `%{"fetch" => %{"outcome" => "ok", "output" => %{…}}}`. Giving the steps before one is how an example
  tests that step alone.

  A run tests the live version, or the draft of a workflow that was never published (or when it is
  asked to, `%{"draft" => true}`). It is another version when the steps changed or another model
  answers one of them, so a comparison says what a change of either did. It acts as the suite's
  reader, whoever ran it first.

  Each example is tried three times unless the suite says otherwise. Its answers are graded by rules
  (`MishkaAutomation.Evals.Check.Value` and the others), and always by "The action would accept it"
  (`MishkaAutomation.Evals.Check.Accepts`). An example no model is asked for has no result, unless it says
  itself that a step would not run (`MishkaAutomation.Evals.Check.Called`).
  """

  use MishkaAutomation.Evals.Subject,
    key: "workflow.steps",
    label: "Workflow steps",
    summary: "Runs a workflow with an example's start and reads what comes out.",
    part: :steps,
    work: "work",
    tries: 3,
    seconds: 300,
    at_once: 3,
    stops: [:publish],
    case_form: MishkaAutomation.Evals.Page.WorkflowCaseForm,
    readers: ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Evals.{Fingerprint, Small, Tried, Worst}
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Comparison
  alias MishkaAutomation.Evals.Example.Expected
  alias MishkaAutomation.Evals.Trial
  alias MishkaAutomation.{Plugins, Workflow}
  alias MishkaAutomation.Workflow.Draft
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  # The trial ends before the runner ends its try, so it can read and remove its run itself.
  @ends_before 20

  @impl true
  def suite,
    do: %{
      name: gettext("Workflow steps"),
      proves: gettext("Its AI steps still give a good answer, from its start to its end."),
      stops: :publish
    }

  @impl true
  def step_types do
    for module <- Plugins.all(:step_types),
        values = Plugins.values(module),
        values.kind in [:ai, :agent],
        do: values.key
  end

  @impl true
  defdelegate unready(site_ids), to: Small

  @impl true
  defdelegate remedy(suite), to: Small

  @impl true
  def checks, do: [%Expected{check: "rule.accepts", options: %{}, must: true}]

  @impl true
  def reason("publish"), do: gettext("Before a publish")
  def reason("baseline"), do: gettext("What runs now, to compare with")
  def reason("skill"), do: gettext("A skill's new version")
  def reason("lesson"), do: gettext("With a proposed lesson")
  def reason("fallback"), do: gettext("On the models it falls back to")
  def reason(_other), do: nil

  @impl true
  def prepare(suite, asked) do
    asked =
      if(is_map_key(asked, "case_ids"),
        do: Map.drop(asked, ~w(draft model skills lesson fallbacks)),
        else: asked
      )

    with {:ok, reader} <- reader(suite),
         {:ok, workflow} <- workflow(suite),
         {draft, tested} = Trial.tested(workflow, asked),
         draft = Tried.put(draft, asked, suite.site_id),
         {:ok, definition} <- definition(draft, workflow),
         {:ok, steps} <- Worst.steps(definition, suite.site_id),
         {:ok, copy} <- copied(workflow, draft) do
      models = Worst.models(steps)
      marks = Fingerprint.of(steps, workflow)

      {:ok,
       %{
         state: %{
           site_id: suite.site_id,
           copy: copy,
           workflow_id: workflow.id,
           reader: reader,
           reads: Trial.reads(definition, suite.site_id),
           steps: steps
         },
         version: {tested, asked["skills"], models},
         reader_id: reader.id,
         model: models |> Enum.join(", ") |> String.slice(0, 200),
         about: %{
           draft: match?({:draft, _draft}, tested),
           models: models,
           steps: marks,
           mark: Comparison.key(marks)
         }
       }}
    end
  end

  @impl true
  def fingerprints(definition, workflow) do
    with {:ok, steps} <- Worst.steps(definition, workflow.site_id),
         do: {:ok, Fingerprint.of(steps, workflow)}
  end

  @impl true
  def with_tried(draft, asked, site_id), do: Tried.put(draft, asked, site_id)

  defp reader(%{reader_id: nil}),
    do: {:error, said(gettext_noop("It acts as nobody yet. Run it once by hand to act as you."))}

  defp reader(suite) do
    case Ash.get(MishkaCmsCore.Accounts.User, suite.reader_id, authorize?: false) do
      {:ok, user} -> {:ok, AccessPermissions.with_permissions(user)}
      _missing -> {:error, said(gettext_noop("The person it acts as is not here any more."))}
    end
  end

  @doc "The workflow `suite` is of, with its live version, or the sentence of why it cannot be tried."
  @spec workflow(struct()) :: {:ok, Workflow.t()} | {:error, String.t()}
  def workflow(suite) do
    Workflow
    |> Ash.Query.filter(id == ^suite.workflow_id)
    |> Ash.Query.load(:live_version)
    |> Ash.read_one(tenant: suite.site_id, authorize?: false)
    |> case do
      {:ok, %{state: :archived}} -> {:error, said(gettext_noop("Its workflow is archived."))}
      {:ok, %{} = workflow} -> {:ok, workflow}
      _gone -> {:error, said(gettext_noop("Its workflow is not here any more."))}
    end
  end

  defp definition(draft, workflow) do
    with {:error, errors} <-
           Draft.definition(draft, workflow.site_id, step_retries: workflow.step_retries) do
      {:error,
       said(gettext_noop("The workflow is not ready to run. {$why}"),
         why: errors |> List.first() |> Map.get(:message)
       )}
    end
  end

  defp copied(workflow, draft) do
    name = plain("default", gettext_noop("Trials of {$name}"), name: workflow.name)

    with {:error, _error} <- Trial.copy(workflow, draft, String.slice(name, 0, 100)) do
      {:error, said(gettext_noop("The workflow could not be made ready for its trials."))}
    end
  end

  @impl true
  def rehearsed(suite, asked) do
    with {:ok, workflow} <- workflow(suite),
         {draft, _tested} = Trial.tested(workflow, asked),
         draft = Tried.put(draft, asked, suite.site_id),
         {:ok, definition} <- definition(draft, workflow),
         {:ok, steps} <- Worst.steps(definition, suite.site_id) do
      {:ok,
       %{
         site_id: suite.site_id,
         reads: Trial.reads(definition, suite.site_id),
         steps: steps,
         models: Worst.models(steps),
         unpriced: Worst.unpriced(steps)
       }}
    end
  end

  @impl true
  def writers(%{steps: steps}) do
    for %{answers: answers} <- steps,
        %{model: model, fallback: fallback} <- answers,
        %{model_id: id} <- [model, fallback],
        uniq: true,
        do: id
  end

  @impl true
  def first_alone?(example, state) do
    marks = Trial.marks(state.reads, example.input)
    map_size(Trial.answers(example.kept, marks)) < map_size(marks) or quiet?(example)
  end

  # An example whose right answer is that nothing happens says so with the rule "It would act" off.
  defp quiet?(example),
    do: Enum.any?(example.expect, &(&1.check == "rule.called" and calls_not?(&1.options)))

  defp calls_not?(options), do: options["called"] == false or options[:called] == false

  @impl true
  def worst(example, state) do
    marks = Trial.marks(state.reads, example.input)
    kept = Trial.answers(example.kept, marks)

    data = %{
      "input" => example.input["start"],
      "steps" => kept |> Trial.pages() |> Map.merge(example.input["given"])
    }

    Worst.of(state.steps, data,
      unread: Trial.unread(marks, kept),
      site_id: state.site_id
    )
  end

  @impl true
  def outcome(example, state) do
    case Trial.run(state.copy, example.input,
           trial_of: state.workflow_id,
           actor: state.reader,
           seconds: __contract_values__().seconds - @ends_before,
           kept: example.kept,
           reads: state.reads
         ) do
      {:ok, %{asked: false, data: data} = tried} -> unasked(tried, data, quiet?(example))
      {:ok, tried} -> {:ok, Map.take(tried, [:data, :cost, :unpriced, :open, :kept])}
      stopped -> stopped
    end
  end

  defp unasked(tried, _data, true),
    do: {:ok, tried |> Map.take([:data, :cost, :unpriced, :open, :kept]) |> Map.put(:once, true)}

  defp unasked(tried, %{"failed" => failed}, false),
    do: {:no_result, Read.stopped(failed), tried}

  defp unasked(tried, _data, false),
    do:
      {:no_result, said(gettext_noop("No step asked a model, so there is nothing to grade.")),
       tried}

  @impl true
  def input(input, _context) do
    case input do
      %{"start" => start} when is_map(start) -> given(input)
      _none -> {:error, gettext("Say what the workflow is started with.")}
    end
  end

  defp given(input) do
    given = input["given"] || %{}

    case is_map(given) and Enum.all?(given, &answer?/1) do
      true -> {:ok, input |> Map.take(["start", "start_key"]) |> Map.put("given", given)}
      false -> {:error, gettext("Each given step needs an outcome and an output.")}
    end
  end

  defp answer?({id, %{"outcome" => outcome} = answer}),
    do: is_binary(id) and is_binary(outcome) and is_map(answer["output"] || %{})

  defp answer?(_other), do: false

  @impl true
  def asks(%{"start" => start}) do
    case Enum.reject(start, fn {_name, value} -> Read.empty?(value) end) do
      [] -> gettext("Started with nothing")
      [{_name, value}] -> Read.short(value)
      values -> values |> Map.new() |> Read.short()
    end
  end

  def asks(_input), do: gettext("Started with nothing")

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
