# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Shadow do
  @moduledoc """
  A draft's prompt beside the live one (#339): after a run of the live version, the draft's step is asked
  the same, and the step's own checks read both answers. The run is over that step by then and never sees
  the other answer.

    * `begun/3`: what a person starts (`MishkaAutomation.PromptShadow :start`), or why it cannot be;
    * `look/1`: one minute of it (its `:look` trigger). It takes the runs of the live version since the
      start whose checks read the step, five at most, and asks the draft's step as a safe trial
      (`MishkaAutomation.Evals.Trial`): every other step answers what it answered in that run, so
      nothing but this step's model is asked and nothing is changed;
    * `of/2`: the newest shadow of each step as it is written, with its counts;
    * `says/1`: what it found, in one or two sentences.

  ## What is compared

  The first answer of the step in the run, before any round to fix it, with the first answer of the
  draft, by the checks the live step has (`MishkaAutomation.Engine.StepChecks.judge/4`). An answer passed
  when none of its checks failed. A run where a check had no answer, on either side, is counted and
  compared with nothing.

  ## What ends it

  It is done after as many runs as asked for. It stops when the draft's step changes, when another version
  goes live, when a person stops it, when a budget holds the model, and when what evals may spend in the
  month is used (`MishkaAutomation.Evals.Month`), which pays for it. It proves nothing by itself and
  publishes nothing: a person reads it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.StepChecks
  alias MishkaAutomation.Evals.{Month, Numbers, Publish, Trial}
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.{Plugins, PromptShadow, PromptShadowAnswer, Run, StepCheck, StepRun}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.{VersionShare, Workflow}
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @a_look 5
  @seconds 60
  # A gate and its join are the engine's own; the steps in them answer what they did.
  @gates ~w(fan_out for_each join)
  @counts [
    :asked,
    :compared,
    :draft_passed,
    :live_passed,
    :worse,
    :better,
    :cost
  ]

  @doc """
  The fields of a shadow of the step `step_id` of the draft of `workflow_id`, or the sentence of why it
  cannot run.
  """
  @spec begun(String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def begun(workflow_id, step_id, site_id) do
    with {:ok, workflow} <- workflow(workflow_id, site_id),
         {:ok, live, step} <- changed(workflow, step_id),
         :ok <- only_asks(step, site_id),
         :ok <- only_asks(live, site_id),
         :ok <- not_stopped(workflow),
         :ok <- checked(live),
         :ok <- pays(site_id) do
      {:ok,
       %{
         step_name: step["name"] || step_id,
         step: Map.take(step, ["type", "settings"]),
         mark: Trial.mark(step),
         number: Share.next(workflow),
         version_id: workflow.live_version_id
       }}
    end
  end

  @doc "Whether the step `step_id` of the draft of `workflow` can run in shadow, whatever its examples say. No query."
  @spec possible?(Workflow.t(), String.t()) :: boolean()
  def possible?(workflow, step_id) do
    with {:ok, live, step} <- changed(workflow, step_id),
         :ok <- only_asks(step, workflow.site_id),
         :ok <- only_asks(live, workflow.site_id),
         :ok <- checked(live) do
      true
    else
      _why_not -> false
    end
  end

  defp workflow(id, site_id) do
    Workflow
    |> Ash.Query.filter(id == ^id and state != :archived and not is_nil(live_version_id))
    |> Ash.Query.load([:live_version, :last_number, :candidate_version])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      %{} = workflow -> {:ok, workflow}
      nil -> {:error, gettext("Its workflow is not live, so no run stands beside the draft.")}
    end
  end

  defp changed(workflow, step_id) do
    live = step(workflow.live_version.definition, step_id)
    draft = drafted(workflow, step_id)

    cond do
      is_nil(live) or is_nil(draft) ->
        {:error, gettext("The live version and the draft do not both have this step.")}

      Trial.mark(live) == Trial.mark(draft) ->
        {:error, gettext("The draft asks this step's model what the live version asks it.")}

      true ->
        {:ok, live, draft}
    end
  end

  defp drafted(workflow, step_id) do
    workflow.draft
    |> Draft.definition(workflow.site_id, step_retries: workflow.step_retries)
    |> case do
      {:ok, definition} -> definition |> Definition.dump() |> step(step_id)
      {:error, _errors} -> nil
    end
  end

  defp step(definition, id), do: Enum.find(definition["steps"] || [], &(&1["id"] == id))

  defp only_asks(%{"settings" => %{"work" => work}}, _site_id) when work in ["mine", "server"],
    do: {:error, gettext("A coding agent does this step, so it is not asked twice.")}

  defp only_asks(step, site_id) do
    if StepChecks.only_asks?(step, site_id),
      do: :ok,
      else:
        {:error,
         gettext("Only a step that asks a model and changes nothing itself can run in shadow.")}
  end

  defp checked(live) do
    case StepChecks.of(live) do
      [] ->
        {:error,
         gettext(
           "The live step has no check, so nothing could say which answer is better. Give it one, publish that, and try again."
         )}

      _checks ->
        :ok
    end
  end

  defp not_stopped(workflow) do
    case Publish.look(workflow) do
      %{state: :unsafe, why: why} ->
        {:error, Enum.join(why, " ")}

      %{state: :tried, run: run, why: why} ->
        case Publish.verdict(run, %{stops: :publish}) do
          {:stop, _why} -> {:error, Enum.join([gettext("Its examples stop it.") | why], " ")}
          _may_run -> :ok
        end

      _not_tried ->
        :ok
    end
  end

  defp pays(site_id) do
    if Month.used_up?(site_id),
      do: {:error, site_id |> SiteLimits.eval_month() |> Decimal.to_string() |> Month.sentence()},
      else: :ok
  end

  ## One minute of it

  @doc "Asks the draft's step for the runs that came since the last look, and ends the shadow when it is over."
  @spec look(PromptShadow.t()) :: :ok
  def look(%{state: :running, site_id: site_id} = shadow) do
    with {:ok, workflow} <- still(shadow),
         {:pays, :ok} <- {:pays, pays(site_id)} do
      shadow
      |> Ash.load!([:asked], tenant: site_id, authorize?: false)
      |> asked(workflow)
    else
      {:pays, {:error, sentence}} -> ended(shadow, :stopped, sentence)
      {:over, state, sentence} -> ended(shadow, state, sentence)
    end
  end

  def look(_ended), do: :ok

  defp still(%{workflow_id: id, version_id: version_id, step_id: step_id, mark: mark} = shadow) do
    with {:ok, workflow} <- workflow(id, shadow.site_id),
         {:live, ^version_id} <- {:live, workflow.live_version_id},
         {:draft, ^mark} <- {:draft, mark(drafted(workflow, step_id))} do
      {:ok, workflow}
    else
      {:error, _not_live} ->
        {:over, :stopped,
         plain("default", gettext_noop("Its workflow is not live any more."), [])}

      {:live, _another} ->
        {:over, :stopped, plain("default", gettext_noop("Another version went live."), [])}

      {:draft, _other} ->
        {:over, :stopped,
         plain("default", gettext_noop("The draft of this step changed since it began."), [])}
    end
  end

  defp mark(nil), do: nil
  defp mark(step), do: Trial.mark(step)

  defp asked(%{asked: asked, wanted: wanted} = shadow, _workflow) when asked >= wanted,
    do: ended(shadow, :done, nil)

  defp asked(shadow, workflow) do
    case runs(shadow, min(@a_look, shadow.wanted - shadow.asked)) do
      [] -> :ok
      runs -> workflow |> copy(shadow) |> answers(runs, shadow, workflow)
    end
  end

  # The runs of the live version whose checks read the step's first answer since the start.
  defp runs(%{step_id: step_id, version_id: version_id} = shadow, count) do
    StepCheck
    |> Ash.Query.filter(
      step_id == ^step_id and round == 1 and inserted_at >= ^shadow.inserted_at and
        step_run.visit == 1 and is_nil(step_run.branch_id) and run.version_id == ^version_id and
        not run.sandbox and
        not exists(PromptShadowAnswer, shadow_id == ^shadow.id and run_id == parent(run_id))
    )
    |> Ash.Query.distinct(:run_id)
    |> Ash.Query.distinct_sort(inserted_at: :asc)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.limit(count)
    |> Ash.Query.select([:run_id])
    |> Ash.read!(tenant: shadow.site_id, authorize?: false)
    |> Enum.map(& &1.run_id)
  end

  # The live version with the draft's words in the one step, its checks left out: they are asked here.
  defp copy(workflow, %{step_id: step_id, step: step}) do
    definition =
      Map.update!(workflow.live_version.definition, "steps", fn steps ->
        Enum.map(steps, &(&1 |> Map.delete("checks") |> asking(step_id, step)))
      end)

    name = plain("default", gettext_noop("Shadow of {$name}"), name: workflow.name)
    Trial.copy(workflow, Draft.of(definition), String.slice(name, 0, 100))
  end

  defp asking(%{"id" => id} = one, id, step), do: Map.merge(one, step)
  defp asking(one, _id, _step), do: one

  defp answers({:error, _error}, _runs, shadow, _workflow),
    do:
      ended(
        shadow,
        :stopped,
        plain("default", gettext_noop("The draft's step does not fit the live version."), [])
      )

  defp answers({:ok, copy}, runs, shadow, workflow) do
    live = step(workflow.live_version.definition, shadow.step_id)

    runs
    |> Enum.reduce_while(:ok, fn run_id, :ok ->
      case answered(run_id, copy, live, shadow, workflow) do
        {:stop, sentence} -> {:halt, {:stop, sentence}}
        _kept -> {:cont, :ok}
      end
    end)
    |> case do
      {:stop, sentence} -> ended(shadow, :stopped, sentence)
      :ok when shadow.asked + length(runs) >= shadow.wanted -> ended(shadow, :done, nil)
      :ok -> shadow |> Ash.Changeset.for_update(:counted, %{}, system(shadow)) |> told()
    end
  end

  defp answered(run_id, copy, live, %{step_id: step_id} = shadow, workflow) do
    run = Ash.get!(Run, run_id, load: [:started_by], tenant: shadow.site_id, authorize?: false)
    started = System.monotonic_time(:millisecond)

    input = %{
      "start" => run.input || %{},
      "start_key" => run.start_key,
      "given" => given(run, workflow.live_version.definition, step_id)
    }

    copy
    |> Trial.run(input,
      trial_of: workflow.id,
      actor: run.started_by,
      seconds: @seconds,
      kept: %{},
      reads: %{}
    )
    |> judged(live, workflow.live_version.definition, run, shadow)
    |> case do
      {:stop, sentence} ->
        {:stop, sentence}

      found ->
        found
        |> Map.merge(%{
          shadow_id: shadow.id,
          run_id: run_id,
          live: live_came(run_id, step_id, shadow.site_id),
          ms: System.monotonic_time(:millisecond) - started
        })
        |> then(&Ash.Changeset.for_create(PromptShadowAnswer, :keep, &1, system(shadow)))
        |> Ash.create!()
    end
  end

  # What the draft read has the marks the run's steps had.
  defp marked(given, data) do
    given
    |> Words.given(data)
    |> Map.update!("steps", fn steps ->
      Map.new(steps, fn {id, step} ->
        {id, Words.beside(step, get_in(data, ["steps", id, "touched"]) || [])}
      end)
    end)
  end

  # Every other step answers what it answered in the run, and one the run never came to asks nobody.
  defp given(run, definition, step_id) do
    came =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and state == :succeeded and step_id != ^step_id)
      |> Ash.Query.select([:step_id, :outcome, :output])
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: run.site_id, authorize?: false)
      |> Map.new(&{&1.step_id, %{"outcome" => &1.outcome, "output" => &1.output || %{}}})

    for %{"id" => id, "type" => type} <- definition["steps"],
        id != step_id and type not in @gates,
        answer = came[id] || never(type),
        into: %{},
        do: {id, answer}
  end

  defp never(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         %{kind: kind, outcomes: [outcome | _others]} when kind != :branch <-
           Plugins.values(module) do
      %{"outcome" => outcome, "output" => %{}}
    else
      _engine_answers -> nil
    end
  end

  defp judged({:stop, sentence}, _live, _definition, _run, _shadow), do: {:stop, sentence}

  defp judged({:no_result, sentence, spent}, _live, _definition, _run, _shadow),
    do: %{draft: :unknown, found: [sentence], cost: spent[:cost]}

  defp judged(
         {:ok, %{data: %{"steps" => steps} = data, cost: cost}},
         live,
         definition,
         run,
         shadow
       ) do
    case steps[shadow.step_id] do
      %{"outcome" => outcome, "output" => output} when is_binary(outcome) ->
        read =
          StepChecks.judge(
            live,
            %{outcome: outcome, output: output},
            marked(%{"input" => run.input || %{}, "steps" => steps}, run.data || %{}),
            %{site_id: shadow.site_id, actor: run.started_by, steps: definition["steps"]}
          )

        %{
          draft: read |> Enum.map(&elem(&1, 1).status) |> StepChecks.came(),
          found: read |> StepChecks.found() |> Enum.take(10),
          cost: costs([cost | Enum.map(read, &elem(&1, 1).cost)])
        }

      _it_failed ->
        %{draft: :fail, found: List.wrap(get_in(data, ["failed", "said"])), cost: cost}
    end
  end

  defp costs(costs) do
    case Enum.reject(costs, &is_nil/1) do
      [] -> nil
      paid -> Enum.reduce(paid, &Decimal.add/2)
    end
  end

  defp live_came(run_id, step_id, site_id) do
    StepCheck
    |> Ash.Query.filter(
      run_id == ^run_id and step_id == ^step_id and round == 1 and step_run.visit == 1
    )
    |> Ash.Query.select([:status])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.status)
    |> StepChecks.came()
  end

  defp ended(shadow, state, why),
    do:
      shadow
      |> Ash.Changeset.for_update(:ended, %{state: state, why: why}, system(shadow))
      |> told()

  # A person may have stopped it in the meantime: then it stays as they left it.
  defp told(changeset) do
    case Ash.update(changeset) do
      {:ok, _shadow} -> :ok
      {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{} | _]}} -> :ok
    end
  end

  defp system(%{site_id: site_id}), do: [tenant: site_id, authorize?: false]

  ## What it found

  @doc """
  The newest shadow of each of `steps` (as a definition of `workflow` has them), with its counts, by the
  step's id and `MishkaAutomation.Evals.Trial.mark/1`: only one of the very words the step asks with. One
  read, none for no step.
  """
  @spec of(Workflow.t(), [map()]) :: %{optional({String.t(), String.t()}) => PromptShadow.t()}
  def of(_workflow, []), do: %{}

  def of(workflow, steps) do
    marks = steps |> Enum.map(&Trial.mark/1) |> Enum.uniq()

    PromptShadow
    |> Ash.Query.filter(workflow_id == ^workflow.id and mark in ^marks)
    |> Ash.Query.load(@counts)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
    |> Map.new(&{{&1.step_id, &1.mark}, &1})
  end

  @doc """
  The shadows of the steps `ids` of the draft of `workflow`, as it is written now, beside its live version:
  only those that compared a run. One read, none without a live version.
  """
  @spec of_draft(Workflow.t(), [String.t()]) :: [PromptShadow.t()]
  def of_draft(%{live_version_id: nil}, _ids), do: []

  def of_draft(workflow, ids) do
    steps = for id <- ids, %{} = step <- [drafted(workflow, id)], do: step

    workflow
    |> of(steps)
    |> Map.values()
    |> Enum.filter(&(&1.version_id == workflow.live_version_id and &1.compared > 0))
    |> Enum.sort_by(& &1.step_name)
  end

  @ready 20

  @doc """
  The prompts of the site of `actor`, or of every site for a master on All sites, that wait for a person: written in a draft as they ran in shadow,
  compared there, no worse than the live version they stood beside, and not published nor answering a
  share of the runs. Of the newest #{@ready} that ended, as `actor` may read them. Two queries.
  """
  @spec ready(map()) :: [PromptShadow.t()]
  def ready(%{site_id: site_id} = actor) do
    shadows = if site_id, do: PromptShadow, else: Reads.every_site(PromptShadow)

    shadows
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(
      state == :done and version_id == workflow.live_version_id and compared > 0 and
        worse <= better and workflow.state != :archived and workflow.listed and
        not exists(VersionShare, workflow_id == parent(workflow_id) and state == :running)
    )
    |> Ash.Query.sort(finished_at: :desc, id: :desc)
    |> Ash.Query.limit(@ready)
    |> Ash.Query.load(workflow: [:id, :name, :draft, :site_id, :step_retries])
    |> Ash.read!(page: false)
    |> Enum.uniq_by(&{&1.workflow_id, &1.step_id})
    |> Enum.filter(&(mark(drafted(&1.workflow, &1.step_id)) == &1.mark))
  end

  @doc "What `shadow`, read with its counts, found so far."
  @spec says(PromptShadow.t()) :: String.t()
  def says(%{asked: 0, state: :running}),
    do: gettext("It waits for the next run of the live version.")

  def says(%{asked: 0}), do: gettext("No run came while it was on.")

  def says(%{compared: 0}),
    do: gettext("The checks had no answer on either side, so nothing is compared yet.")

  def says(%{compared: of} = shadow) do
    [
      gettext(
        ".input {$count :number}\n.match $count\none {{In 1 run, v{$number} passed the checks in {$draft} and the live version in {$live}.}}\n* {{In {$count} runs, v{$number} passed the checks in {$draft} and the live version in {$live}.}}",
        count: of,
        draft: shadow.draft_passed,
        live: shadow.live_passed,
        number: to_string(shadow.number)
      ),
      shadow.worse |> Numbers.compare(shadow.better, of) |> means(of)
    ]
    |> Enum.join(" ")
  end

  defp means(:too_few, _of), do: gettext("That is too few to tell a change from luck.")
  defp means(:same, _of), do: gettext("No run came out another way.")
  defp means(:even, _of), do: gettext("Neither is better by that.")
  defp means(:luck, _of), do: gettext("That can be luck.")

  defp means(proven, _of) when proven in [:better, :worse],
    do: gettext("That is unlikely to be luck.")

  defp means(:looks_better, of),
    do: gettext("It looks better, but {$of} runs cannot prove it.", of: of)

  defp means(:looks_worse, of),
    do: gettext("It looks worse, but {$of} runs cannot prove it.", of: of)
end
