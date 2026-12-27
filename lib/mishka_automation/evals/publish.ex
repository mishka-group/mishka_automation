# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Publish do
  @moduledoc """
  What the examples of a workflow say of its draft before it is published (#332).

  A publish asks them only when something its models are sent changed: a step that asks one
  (`c:MishkaAutomation.Evals.Subject.step_types/0`) with other settings, a new one, or one that is gone
  (`changed/2`, with no query). Another delay, title or start changes none.

    * `look/1` says where a workflow stands: a step of it asks a model that failed Safety
      (`:unsafe`, `MishkaAutomation.Evals.Safety`), nothing to try, no example yet, to try, being tried, or
      tried, with the run of the draft as it is now. A run belongs to the draft by its `mark`, the
      fingerprint of all its models are sent (`c:MishkaAutomation.Evals.Subject.fingerprints/2`), so a
      draft that changed since is to try again, and one put back finds its run.
    * `asking/1` is what "Try its examples" asks the suite (`MishkaAutomation.EvalSuite :ask` with
      `draft`): the draft on every example, each beside its answer on the live version. An example that
      passed through no changed step keeps that answer; one the live version was not asked yet is
      asked on both (`MishkaAutomation.Evals.Runner`, "A publish").
    * `verdict/2` reads the gates of that run (`MishkaAutomation.Evals.Gate`) as one answer.
    * `refusal/3` is what a publish that must wait answers, and `kept/2` what its version keeps.

  ## The answers

  | Answer | When | A publish |
  |---|---|---|
  | `:open` | nothing got worse that is worth a look | goes on |
  | `:warn` | it looks worse, or an example is unsteady | goes on, and says so |
  | `:not_checked` | not tried, or too little came back to say | asks "Publish without the check?" |
  | `:stop` | an example that must pass fails on every try, or a drop that is not luck | is refused; a master and the site's owner publish it with a reason |

  A suite whose "A failure stops" is "Nothing, it warns" stops nothing: its `:stop` is a `:warn`, and what
  it could not check goes on and says so (`holds?/1`). An earlier version published again waits for no example, since it is the way back. A model that failed Safety
  stops a publish for everyone, with a reason or without; the second model of a job is left out instead
  (`left_out`), and stops one only where the site says so (`MishkaAutomation.Settings.SecondModel`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]
  import MishkaAutomation.Evals.Why, only: [is_tried: 1]

  require Ash.Query

  alias MishkaAutomation.{EvalRun, EvalSuite, Plugins, Workflow}
  alias MishkaAutomation.Evals.{Comparison, Provide, Safety}
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @least 6
  @order [:stop, :not_checked, :warn, :open]

  @typedoc "What a publish may do by the examples."
  @type said :: :open | :warn | :stop | :not_checked

  @typedoc "What a failure of a suite stops: the suite itself, or its `stops` alone."
  @type stops :: %{:stops => atom(), optional(atom()) => term()}

  @typedoc "Where a workflow stands (`look/1`), `job` the model job a model that failed Safety is picked for, and `left_out` its jobs whose second model is left out, each once."
  @type t :: %{
          state: :unsafe | :nothing | :no_example | :to_try | :waits | :running | :tried,
          changed: [%{id: String.t(), name: String.t()}],
          suite: EvalSuite.t() | nil,
          mark: String.t() | nil,
          run: EvalRun.t() | nil,
          said: said(),
          why: [String.t()],
          job: String.t() | nil,
          left_out: [Safety.held()]
        }

  @doc "The fewest examples both versions must have answered before a comparison is worth reading."
  @spec least() :: pos_integer()
  def least, do: @least

  ## What changed

  @doc """
  The steps whose model is sent something else by `draft` than by `live` (built definitions as
  `MishkaAutomation.Workflow.Definition.dump/1` gives them, `live` nil before the first publish), in the
  draft's order, the ones that are gone last. None for a draft with no such step: it has no answer to
  try. No query.
  """
  @spec changed(map(), map() | nil) :: [%{id: String.t(), name: String.t()}]
  def changed(draft, live) do
    types = Provide.step_types()

    case asking_steps(draft, types) do
      [] -> []
      now -> changed_of(now, asking_steps(live, types))
    end
  end

  @doc "Whether a step of `definition`, a draft or a built definition, asks a model its examples try. No query."
  @spec asks?(map() | nil) :: boolean()
  def asks?(definition), do: asking_steps(definition, Provide.step_types()) != []

  defp changed_of(now, before) do
    old = Map.new(before)

    for {id, step} <- now ++ Enum.reject(before, &List.keymember?(now, elem(&1, 0), 0)),
        same?(List.keyfind(now, id, 0), old[id]) == false,
        do: %{id: id, name: step["name"] || id}
  end

  defp asking_steps(nil, _types), do: []

  # A stored draft may hold anything there, which its problems say.
  defp asking_steps(definition, types) do
    for %{"type" => type} = step <- List.wrap(definition["steps"]),
        type in types,
        do: {step["id"], step}
  end

  defp same?({_id, %{} = now}, %{} = before),
    do: {now["type"], now["settings"]} == {before["type"], before["settings"]}

  defp same?(_now, _before), do: false

  @doc "Where `workflow` stands, read with its `live_version` (see the moduledoc). At most six queries; one when nothing its models are sent changed, none for a draft that asks no model."
  @spec look(Workflow.t()) :: t()
  def look(workflow) do
    case Draft.definition(workflow.draft, workflow.site_id, step_retries: workflow.step_retries) do
      {:ok, definition} -> look(workflow, definition, live(workflow))
      {:error, _errors} -> nothing([])
    end
  end

  defp live(%{live_version: %{definition: definition}}), do: definition
  defp live(_never_published), do: nil

  @doc "Where `workflow` stands with the built `definition` of its draft, `live` the one that runs now."
  @spec look(Workflow.t(), Definition.t(), map() | nil) :: t()
  def look(workflow, definition, live) do
    dumped = Definition.dump(definition)

    {held, left_out} =
      dumped["steps"] |> Safety.found(workflow.site_id) |> Enum.split_with(& &1.holds?)

    look =
      case held do
        [] -> by_examples(workflow, definition, live)
        [first | _more] -> unsafe(first)
      end

    %{look | left_out: Enum.uniq_by(left_out, & &1.job)}
  end

  defp unsafe(%{why: why, mend: mend, job: job}),
    do: %{nothing([]) | state: :unsafe, said: :stop, why: [why, mend], job: job}

  @doc """
  The same by its examples alone, whatever Safety said of its models, for a reader that has that already
  (the editor's Audit). At most five queries, none when nothing its models are sent changed.
  """
  @spec by_examples(Workflow.t(), Definition.t(), map() | nil) :: t()
  def by_examples(workflow, definition, live) do
    case definition |> Definition.dump() |> changed(live) do
      [] -> nothing([])
      changed -> drafted(changed, suite(workflow), definition, workflow)
    end
  end

  defp nothing(changed),
    do: %{
      state: :nothing,
      changed: changed,
      suite: nil,
      mark: nil,
      run: nil,
      said: :open,
      why: [],
      job: nil,
      left_out: []
    }

  defp drafted(changed, suite, _definition, _workflow)
       when is_nil(suite) or suite.cases_count == 0,
       do: %{nothing(changed) | state: :no_example, suite: suite}

  defp drafted(changed, suite, definition, workflow) do
    case fingerprints(suite, definition, workflow) do
      {:ok, steps} -> stands(suite, Comparison.key(steps), changed)
      {:error, sentence} -> %{untried(suite, changed) | why: [sentence]}
    end
  end

  @doc """
  Where `suite` stands with something that is not live yet: `mark` is the fingerprint of all its models
  are sent by it, and `changed` the steps it changes. One query, and what its gates say.
  """
  @spec stands(EvalSuite.t(), String.t(), [map()]) :: t()
  def stands(suite, mark, changed) do
    run = run(suite, mark)
    read(%{untried(suite, changed) | mark: mark, run: run, state: state(run, suite, mark)})
  end

  @doc "Where `suite` stands before it was asked about `changed`. No query."
  @spec untried(EvalSuite.t(), [map()]) :: t()
  def untried(suite, changed),
    do: %{nothing(changed) | state: :to_try, suite: suite, said: :not_checked}

  defp suite(workflow) do
    EvalSuite
    |> Ash.Query.filter(workflow_id == ^workflow.id and kind == :workflow)
    |> Ash.Query.load([:cases_count, :cases_changed_at])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)
  end

  @doc """
  What the models of a workflow are sent by `definition`, a fingerprint a step, as the subject of
  `suite` reads it; a sentence when one of them has no model to ask.
  """
  @spec fingerprints(EvalSuite.t(), Definition.t(), Workflow.t()) ::
          {:ok, %{optional(String.t()) => String.t()}} | {:error, String.t()}
  def fingerprints(suite, definition, workflow) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- function_exported?(subject, :fingerprints, 2) do
      subject.fingerprints(definition, workflow)
    else
      _none -> {:ok, %{}}
    end
  end

  @doc "The newest run of `suite` for a publish, whichever draft it tried; its state and how far it is."
  @spec newest(EvalSuite.t()) :: EvalRun.t() | nil
  def newest(suite) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id and why in ["publish", "baseline"])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id, :state, :done])
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
  end

  # The newest run of this very draft: the draft's own, one that tried the same model on it, the one
  # before it that asks the live version, or one that could not begin.
  defp run(suite, mark) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.filter(^drafts_own(mark) or ^same_model(mark) or ^before_it(mark))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
  end

  defp drafts_own(mark),
    do:
      expr(
        why in ["publish", "skill"] and
          (fragment("?->>'mark' = ?", about, ^mark) or
             (state == :failed and fragment("?->>'mark' = ?", asked_for, ^mark)))
      )

  defp same_model(mark),
    do:
      expr(
        why == "model" and state in [:running, :apart] and
          is_nil(fragment("?->'only'", asked_for)) and fragment("?->>'mark' = ?", about, ^mark)
      )

  defp before_it(mark),
    do: expr(why == "baseline" and fragment("?->>'mark' = ?", asked_for, ^mark))

  defp state(%{state: :running}, _suite, _mark), do: :running

  defp state(run, %{asked_at: %DateTime{}, asked_why: why, asked_for: asked}, mark)
       when why in ["publish", "skill"] do
    if Map.get(asked || %{}, "mark") == mark, do: :waits, else: state(run, nil, mark)
  end

  defp state(%{why: why}, _suite, _mark) when is_tried(why), do: :tried
  defp state(%{why: "baseline", state: ended}, _suite, _mark) when ended != :apart, do: :tried
  defp state(_none, _suite, _mark), do: :to_try

  defp read(%{state: :tried, run: run, suite: suite} = look) do
    {said, why} = verdict(run, suite)
    %{look | said: said, why: why}
  end

  defp read(look), do: look

  ## What the gates say

  @doc """
  The gates of `run` as one answer, the strongest first, with every sentence of that answer: a stop,
  then what is not checked, then a warning. `suite` may have turned its stops into warnings.
  """
  @spec verdict(EvalRun.t(), stops()) :: {said(), [String.t()]}
  def verdict(%{state: state} = run, _suite) when state in [:failed, :stopped],
    do: {:not_checked, List.wrap(run.failure)}

  def verdict(run, suite) do
    answers =
      for {_key, %{"said" => said, "why" => why}} <- Enum.sort(run.gates),
          do: {lowered(said, suite), why}

    said = Enum.find(@order, :not_checked, &List.keymember?(answers, &1, 0))
    {said, for({^said, why} <- answers, why != "", do: why)}
  end

  defp lowered("stop", suite), do: if(stops?(suite), do: :stop, else: :warn)
  defp lowered(said, _suite), do: Enum.find(@order, :not_checked, &(to_string(&1) == said))

  @doc "Whether a failure of `suite` may stop a publish."
  @spec stops?(stops()) :: boolean()
  def stops?(%{stops: stops}), do: stops in [:publish, :everything]

  @doc "Whether `actor` may publish what the examples stop, with a reason: a master, and the site's owner."
  @spec may_anyway?(map() | nil) :: boolean()
  def may_anyway?(nil), do: false

  def may_anyway?(actor),
    do: AdminSite.master?(actor) or AccessPermissions.match?(actor, %{}, permissions: @all)

  @doc """
  Whether what was tried is worth another try, of a `look` whose `suite` has its `cases_count` and
  `cases_changed_at`: one that could not say or warned, and one stopped by examples that changed since. The
  same examples of a stop asked again would only try their luck. No query.
  """
  @spec again?(t()) :: boolean()
  def again?(%{state: :tried, said: :not_checked} = look), do: not too_few?(look)
  def again?(%{state: :tried, said: :warn}), do: true

  def again?(%{state: :tried, said: :stop, suite: suite, run: run}),
    do:
      suite.cases_count != run.cases or
        DateTime.after?(suite.cases_changed_at || run.inserted_at, run.inserted_at)

  def again?(_look), do: false

  # Fewer examples than it takes to compare: asked again, they are as few.
  defp too_few?(%{run: %{against_id: id}, suite: %{cases_count: count}}) when is_binary(id),
    do: count < @least

  defp too_few?(_look), do: false

  @doc """
  Whether what was not checked at `look` must be told before it goes live: never by a suite that stops
  nothing. No query.
  """
  @spec holds?(map()) :: boolean()
  def holds?(%{said: :not_checked, suite: suite}), do: stops?(suite)
  def holds?(_look), do: false

  @doc """
  What a publish at `look` must be told first, nil when it may go on: `unchecked: true` publishes what
  was not checked, and `anyway`, a reason, what is stopped.
  """
  @spec refusal(t(), map(), map() | nil) :: String.t() | nil
  def refusal(%{state: state}, _given, _actor) when state in [:nothing, :no_example], do: nil
  def refusal(%{state: :unsafe, why: why}, _given, _actor), do: Enum.join(why, " ")
  def refusal(%{said: said}, _given, _actor) when said in [:open, :warn], do: nil

  def refusal(%{said: :not_checked} = look, given, actor) do
    cond do
      not holds?(look) or given[:unchecked] == true -> nil
      reason?(given[:anyway]) and may_anyway?(actor) -> nil
      true -> not_checked(look)
    end
  end

  def refusal(%{said: :stop, why: why}, given, actor) do
    case {reason?(given[:anyway]), may_anyway?(actor)} do
      {true, true} ->
        nil

      {true, false} ->
        gettext("Its examples stop it. Only the site's owner or a master publishes it anyway.")

      _no_reason ->
        gettext("Its examples stop it. {$why}", why: Enum.join(why, " "))
    end
  end

  @doc """
  What `refusal/3` waits for in a few words, for a line that names it beside others; nil when a publish
  may go on.
  """
  @spec missing(t(), map(), map() | nil) :: String.t() | nil
  def missing(look, given, actor) do
    case {refusal(look, given, actor), look} do
      {nil, _look} -> nil
      {_why, %{state: :unsafe}} -> gettext("A model did not pass Safety")
      {_why, %{said: :stop}} -> gettext("Its examples stop it")
      {_why, _not_checked} -> gettext("Its examples have not checked it")
    end
  end

  defp reason?(reason), do: is_binary(reason) and String.trim(reason) != ""

  defp not_checked(%{state: state}) when state in [:waits, :running],
    do: gettext("Its examples are being tried. Wait for them, or publish it without the check.")

  defp not_checked(%{state: :tried, why: [_first | _rest] = why} = look) do
    why = Enum.join(why, " ")

    if too_few?(look),
      do:
        gettext("Its examples could not check it. {$why} Or publish it without the check.",
          why: why
        ),
      else:
        gettext(
          "Its examples could not check it. {$why} Try them again, or publish it without the check.",
          why: why
        )
  end

  defp not_checked(_to_try),
    do:
      gettext(
        "Its examples did not check this draft yet. Try them, or publish it without the check."
      )

  @doc """
  What the version published at `look` keeps of it, nil when it has no example or no step of it asks a
  model: what the examples said, their counts, the first that must pass or got worse (`worst`, at most
  five, each `name` with what was `said`), and the reason of who published it anyway.
  """
  @spec kept(t(), map()) :: map() | nil
  def kept(%{state: :no_example}, _given), do: nil
  def kept(%{state: :nothing}, _given), do: nil

  def kept(look, given) do
    %{
      "said" => to_string(look.said),
      "why" => look.why,
      "run_id" => tried(look) && look.run.id,
      "anyway" => if(look.said in [:stop, :not_checked], do: given[:anyway])
    }
    |> Map.merge(counts(tried(look) && look.run))
    |> Map.put("worst", worst(tried(look) && look.run))
    |> Map.reject(fn {_key, value} -> value in [nil, [], ""] end)
  end

  defp tried(%{state: :tried, run: %{state: :apart}}), do: true
  defp tried(_look), do: false

  defp worst(%EvalRun{report: %{"publish" => kept}}) do
    (List.wrap(kept["must"]) ++ List.wrap(kept["worst"]))
    |> Enum.uniq_by(& &1["case_id"])
    |> Enum.take(5)
    |> Enum.map(&Map.take(&1, ["name", "said"]))
  end

  defp worst(_not_tried), do: nil

  defp counts(%EvalRun{} = run),
    do: %{
      "cases" => run.cases,
      "passing" => run.passing,
      "worse" => run.worse,
      "better" => run.better,
      "no_result" => run.no_result
    }

  defp counts(_not_tried), do: %{}

  ## Asking

  @doc """
  What a run of `suite` that tries its workflow's draft before a publish is asked for, or the sentence
  of why there is nothing to try.
  """
  @spec asking(EvalSuite.t()) :: {:ok, map()} | {:error, String.t()}
  def asking(%{kind: kind}) when kind != :workflow,
    do: {:error, gettext("Only the suite of a workflow tries a draft.")}

  def asking(suite) do
    workflow =
      Ash.get!(Workflow, suite.workflow_id,
        tenant: suite.site_id,
        load: [:live_version],
        authorize?: false
      )

    with {:ok, definition} <- definition(workflow),
         %{state: state, changed: changed, mark: mark}
         when state not in [:nothing, :no_example] and is_binary(mark) <-
           look(workflow, definition, live(workflow)) do
      asked = beside(mark, changed, live(workflow), live_marks(suite, workflow))
      {:ok, Map.put(asked, "draft", true)}
    else
      {:error, sentence} -> {:error, sentence}
      %{state: :nothing} -> {:error, gettext("Nothing its models are sent changed.")}
      %{state: :no_example} -> {:error, gettext("It has no example yet.")}
      %{why: why} -> {:error, Enum.join(why, " ")}
    end
  end

  @doc """
  What a run is asked for that puts what it tries beside what runs now: the `mark` of all its models are
  sent, the steps that `changed` since `now`, the definition that runs (nil when every example is
  asked), and the `marks` of that one, nil when they are not known.
  """
  @spec beside(String.t(), [map()], map() | nil, map() | nil) :: map()
  def beside(mark, changed, now, marks),
    do: %{"mark" => mark, "changed" => touched(changed, now), "live" => marks}

  # An example passes through a new step only on the draft, so with one every example is asked.
  defp touched(changed, live) do
    ids = Enum.map(changed, & &1.id)
    known = for step <- (live || %{})["steps"] || [], do: step["id"]
    if ids -- known == [], do: ids
  end

  defp definition(workflow) do
    with {:error, _errors} <-
           Draft.definition(workflow.draft, workflow.site_id, step_retries: workflow.step_retries),
         do: {:error, gettext("The draft is not ready. Its open steps say what is missing.")}
  end

  # What the live version sends now: a result under other marks says nothing of today.
  defp live_marks(suite, %{live_version: %{definition: stored}} = workflow) do
    with {:ok, definition} <- Definition.builder(stored),
         {:ok, steps} <- fingerprints(suite, definition, workflow) do
      steps
    else
      _cannot_run -> nil
    end
  end

  defp live_marks(_suite, _never_published), do: nil

  @doc """
  Whether `run` tested what `suite` tests now: false when its workflow, a model, a skill or a lesson
  changed since, nil when nobody can say. Four queries at most.
  """
  @spec current?(EvalRun.t() | nil, EvalSuite.t()) :: boolean() | nil
  def current?(%{about: %{"steps" => steps}}, %{workflow_id: id} = suite) when is_binary(id) do
    workflow =
      Ash.get!(Workflow, id,
        tenant: suite.site_id,
        load: [:live_version],
        authorize?: false
      )

    now =
      case workflow.live_version do
        nil ->
          with {:ok, definition} <- definition(workflow),
               {:ok, marks} <- fingerprints(suite, definition, workflow),
               do: marks

        _version ->
          live_marks(suite, workflow)
      end

    if is_map(now), do: now == steps
  end

  def current?(_run, _suite), do: nil
end
