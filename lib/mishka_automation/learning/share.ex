# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Share do
  @moduledoc """
  A draft that takes a share of the runs beside the live version (#342), as a version that is not live
  (`MishkaAutomation.VersionShare`): one new run in twenty, say, answers with it for real.

    * `begun/3`: what a person starts, or why it cannot be;
    * `picked?/2`: whether a run takes it, from the run's own id, so each node says the same and a run
      that goes on after a restart keeps its version;
    * `look/1`: what the runs of both came to since the start, each minute (its `:look` trigger); it takes the
      version back when that does harm;
    * `published/2`: a publish ends it;
    * `counts/1`, `says/1`, `pace/2`: what a person reads.

  ## What may take a share

  A draft that differs in its steps alone: the start of a run and its input are the live version's. It may not
  ask a person less: a step that asks one stays, and so does the risk class of a step
  (`MishkaAutomation.Trust.Gate`). Its examples have not stopped it, a changed step that can run in
  shadow did, or a person went on without, and a person said yes to its steps that cannot be taken back.

  ## What is compared

  Runs, for they are what is picked: a run went well when it succeeded, no check failed on a step's first
  answer and no person refused a card of it. Both versions are read over the same days, sandbox runs aside. Under
  20 runs nothing is told from luck; from there on the two groups are compared by
  `MishkaAutomation.Evals.Numbers.apart/4`.

  ## What takes it back

  A check that must hold failed in a run, also after its rounds to fix it; people refused two of its cards
  because the answer was wrong; a run of it failed while none of the live version's did; or it is worse and that
  is unlikely to be luck. The runs that are going end on their version. Nothing makes it live but a publish.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.Evals.{Numbers, Publish}
  alias MishkaAutomation.Learning.Shadow
  alias MishkaAutomation.Resources.Changes.Publish, as: Ready
  alias MishkaAutomation.{Run, StepCheck, Version, VersionShare, Wait, Workflow}
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @least 20
  @too_long 60
  @shares [5, 10, 25, 50]
  @ended [:succeeded, :failed]
  @open [:held, :queued, :running]
  @wrong [:wrong, :should_not]
  @refused [:rejected, :changes]
  @answered [:approved | @refused]
  @ranks %{nil => 0, "read" => 1, "undo" => 2, "outside" => 3, "permanent" => 4}

  @typedoc "What the runs of one version came to: `well` of the `ended` ones, and what went wrong in them."
  @type count :: %{
          started: non_neg_integer(),
          ended: non_neg_integer(),
          well: non_neg_integer(),
          failed: non_neg_integer(),
          held: non_neg_integer(),
          answered: non_neg_integer(),
          approved: non_neg_integer(),
          wrong: non_neg_integer()
        }

  @doc "The fewest ended runs it takes to tell anything."
  @spec least() :: pos_integer()
  def least, do: @least

  @doc "The shares to pick from, of a hundred runs."
  @spec shares() :: [pos_integer()]
  def shares, do: @shares

  @doc "Whether the run `id` takes the version that has `share` of a hundred runs."
  @spec picked?(String.t(), pos_integer()) :: boolean()
  def picked?(id, share), do: :erlang.phash2(id, 100) < share

  ## Starting one

  @doc """
  The fields of a new share of the runs for the draft of the workflow `id`, its version made, or the field and
  the sentence of why it cannot be. `yes`: `:acts` to its steps that cannot be taken back, `:unshadowed` to a
  changed step that did not run in shadow.
  """
  @spec begun(String.t(), map(), map()) :: {:ok, map()} | {:error, atom(), String.t()}
  def begun(id, yes, %{site_id: site_id, actor: actor}) do
    with {:ok, workflow} <- workflow(id, site_id),
         {:ok, definition} <- ready(workflow, actor),
         live = workflow.live_version.definition,
         draft = Definition.dump(definition),
         :ok <- alike(live, draft),
         :ok <- asks_as_before(live, draft, site_id),
         look = Publish.look(workflow, definition, live),
         :ok <- tried(look),
         :ok <- shadowed(workflow, look.changed, yes),
         {:ok, acts} <- acts(draft, site_id, yes),
         {:ok, version} <- version(workflow, draft, look, actor) do
      {:ok, %{version_id: version.id, beside_id: workflow.live_version_id, acts: acts}}
    end
  end

  defp workflow(id, site_id) do
    Workflow
    |> Ash.Query.filter(id == ^id and state == :active and not is_nil(live_version_id))
    |> Ash.Query.load([:live_version, :last_number])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      %{live_mode: :memory} ->
        {:error, :workflow_id,
         gettext("Its runs are memory runs, which are not kept, so nothing could be compared.")}

      %{} = workflow ->
        {:ok, workflow}

      nil ->
        {:error, :workflow_id, gettext("Only a workflow that is live and on can share its runs.")}
    end
  end

  defp ready(workflow, actor) do
    case Ready.ready(workflow, actor) do
      {:ok, definition} -> {:ok, definition}
      {:error, sentences} -> {:error, :workflow_id, Enum.join(sentences, " ")}
    end
  end

  # A run is picked once it starts, so both versions must start alike.
  defp alike(live, draft) do
    cond do
      live["steps"] == draft["steps"] and live["edges"] == draft["edges"] ->
        {:error, :workflow_id, gettext("The draft does what the live version does.")}

      starts(live) != starts(draft) ->
        {:error, :workflow_id,
         gettext(
           "The draft changes how a run starts or what it is given, so the two cannot share the runs. Publish it instead."
         )}

      run_mode(draft) == "memory" ->
        {:error, :workflow_id, gettext("A memory run is not kept, so nothing could be compared.")}

      true ->
        :ok
    end
  end

  # Where a run begins is a trigger's `entry`. The group it is in is not compared: a main start names it
  # or not (`MishkaAutomation.Workflow.Trigger`).
  defp starts(definition),
    do: {definition["inputs"], Enum.map(definition["triggers"], &Map.delete(&1, "group"))}

  defp run_mode(definition), do: get_in(definition, ["limits", "run_mode"])

  defp asks_as_before(live, draft, site_id) do
    now = Map.new(draft["steps"], &{&1["id"], &1})

    case Enum.find(live["steps"], &less?(&1, now[&1["id"]], site_id)) do
      nil ->
        :ok

      step ->
        {:error, :workflow_id,
         gettext(
           "\"{$step}\" would ask a person less than it does in the live version. Publish the draft instead.",
           step: step["name"] || step["id"]
         )}
    end
  end

  defp less?(was, now, site_id) do
    before = Gate.of(was, site_id)

    case {before.kind, now} do
      {:human, nil} -> true
      {_kind, nil} -> false
      {kind, now} -> weaker?(before, Gate.of(now, site_id), kind)
    end
  end

  defp weaker?(before, after_it, kind),
    do:
      (kind == :human and after_it.kind != :human) or
        (before.risk_class != nil and after_it.risk_class == nil)

  defp tried(look) do
    case Publish.refusal(look, %{}, nil) do
      nil -> :ok
      sentence -> {:error, :workflow_id, sentence}
    end
  end

  defp shadowed(_workflow, _changed, %{unshadowed: true}), do: :ok

  defp shadowed(workflow, changed, _yes) do
    case unshadowed(workflow, changed) do
      [] ->
        :ok

      names ->
        {:error, :unshadowed,
         gettext(
           "It did not run in shadow yet: {$steps}. Do that first, or say that you go on without.",
           steps: Enum.join(names, ", ")
         )}
    end
  end

  @doc "The changed steps of the draft of `workflow`, by name, that can run in shadow and never compared a run there."
  @spec unshadowed(Workflow.t(), [%{id: String.t(), name: String.t()}]) :: [String.t()]
  def unshadowed(_workflow, []), do: []

  def unshadowed(workflow, changed) do
    did = workflow |> Shadow.of_draft(Enum.map(changed, & &1.id)) |> Enum.map(& &1.step_id)
    for %{id: id, name: name} <- changed, id not in did, Shadow.possible?(workflow, id), do: name
  end

  defp acts(draft, site_id, yes) do
    case {lasting(draft, site_id), yes} do
      {[_ | _] = names, %{acts: false}} ->
        {:error, :acts,
         gettext("These steps cannot be taken back: {$steps}. Say yes to them first.",
           steps: Enum.join(names, ", ")
         )}

      {names, _yes} ->
        {:ok, names}
    end
  end

  @doc "The steps of `definition`, by name, whose work leaves the site or cannot be taken back."
  @spec lasting(map(), String.t()) :: [String.t()]
  def lasting(definition, site_id) do
    for step <- definition["steps"],
        @ranks[step |> Gate.of(site_id) |> Gate.kind()] >= 3,
        uniq: true,
        do: step["name"] || step["id"]
  end

  defp version(workflow, draft, look, actor) do
    Version
    |> Ash.Changeset.for_create(
      :create_candidate,
      %{
        workflow_id: workflow.id,
        number: workflow.last_number + 1,
        definition: draft,
        published_by_id: actor && actor.id,
        evals: Publish.kept(look, %{})
      },
      tenant: workflow.site_id,
      authorize?: false
    )
    |> Ash.create()
    |> case do
      {:ok, version} -> {:ok, version}
      {:error, error} -> {:error, :workflow_id, Workflow.States.message(error)}
    end
  end

  @doc """
  The number the draft of `workflow` (read with its `last_number` and its `candidate_version`) has when it is
  published: that of the version with a share of the runs when it does what that one does, else a new one.
  """
  @spec next(Workflow.t()) :: pos_integer()
  def next(%{candidate_version: %Version{number: number, definition: stored}} = workflow) do
    case drafted(workflow) do
      {:ok, definition} ->
        if(Definition.dump(definition) == stored, do: number, else: workflow.last_number + 1)

      {:error, _errors} ->
        workflow.last_number + 1
    end
  end

  def next(workflow), do: (workflow.last_number || 0) + 1

  @doc """
  The share of the runs the draft of `workflow` (read as `next/1` wants it) takes now, with its counts; nil when
  it takes none or was changed since. Two reads, none without a share.
  """
  @spec of_draft(Workflow.t()) :: %{share: VersionShare.t(), counts: map()} | nil
  def of_draft(%{candidate_version: %Version{id: id, number: number}} = workflow) do
    with ^number <- next(workflow),
         %{} = share <-
           VersionShare
           |> Ash.Query.filter(version_id == ^id and state == :running)
           |> Ash.read_one!(tenant: workflow.site_id, authorize?: false) do
      %{share: share, counts: counts(share)}
    else
      _none -> nil
    end
  end

  def of_draft(_workflow), do: nil

  defp drafted(workflow),
    do:
      Draft.definition(workflow.draft, workflow.site_id,
        step_retries: workflow.step_retries,
        run_mode: workflow.run_mode
      )

  @doc "The workflow of a share that just began sends it its runs."
  @spec set(VersionShare.t()) :: {:ok, VersionShare.t()} | {:error, term()}
  def set(%{state: :running} = share),
    do: candidate(share, %{candidate_version_id: share.version_id, candidate_share: share.share})

  @doc "The workflow of a share that ended sends every new run to its live version."
  @spec cleared(Ash.Changeset.t(), VersionShare.t(), map()) ::
          {:ok, VersionShare.t()} | {:error, term()}
  def cleared(_changeset, share, _context),
    do: candidate(share, %{candidate_version_id: nil, candidate_share: nil})

  defp candidate(share, given) do
    Workflow
    |> Ash.get!(share.workflow_id, tenant: share.site_id, authorize?: false)
    |> Ash.Changeset.for_update(:set_candidate, given, tenant: share.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _workflow} -> {:ok, share}
      {:error, error} -> {:error, error}
    end
  end

  ## Passing it over

  @doc """
  The fields that say a person goes on with the draft of the workflow `id` without a share of its runs, or why
  they need not: its runs come often enough.
  """
  @spec passed_over(String.t(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def passed_over(id, site_id) do
    case workflow(id, site_id) do
      {:ok, workflow} -> workflow |> days(50) |> long?() |> over(workflow)
      {:error, _field, sentence} -> {:error, sentence}
    end
  end

  defp over(true, workflow),
    do: {:ok, %{state: :passed_over, beside_id: workflow.live_version_id, mark: mark(workflow)}}

  defp over(false, _workflow),
    do: {:error, gettext("Its runs come often enough to try it on a share of them.")}

  @doc "Names the draft of `workflow` as its steps are written now; nil for one that does not build."
  @spec mark(Workflow.t()) :: String.t() | nil
  def mark(workflow) do
    case drafted(workflow) do
      {:ok, definition} ->
        steps = Definition.dump(definition)["steps"]
        Base.encode16(:crypto.hash(:sha256, :erlang.term_to_binary(steps, [:deterministic])))

      {:error, _errors} ->
        nil
    end
  end

  @doc """
  In how many days #{@least} runs come of a version that takes `share` of a hundred, at the pace of the last thirty;
  `:never` for a workflow with no run in them. One read.
  """
  @spec days(Workflow.t(), pos_integer()) :: pos_integer() | :never
  def days(workflow, share), do: workflow |> lately() |> in_days(share)

  defp lately(workflow) do
    Run
    |> Ash.Query.filter(
      workflow_id == ^workflow.id and not sandbox and inserted_at > ago(30, :day)
    )
    |> Ash.count!(tenant: workflow.site_id, authorize?: false)
  end

  defp in_days(0, _share), do: :never
  defp in_days(runs, share), do: ceil(@least * 30 * 100 / (runs * share))

  @doc "Whether so many `days` are too long to wait for."
  @spec long?(pos_integer() | :never) :: boolean()
  def long?(:never), do: true
  def long?(days), do: days > @too_long

  @doc "The sentence of `days/2`."
  @spec pace(pos_integer() | :never) :: String.t()
  def pace(:never),
    do: gettext("It had no run in the last 30 days, so a share of them would tell nothing.")

  def pace(days) when days <= @too_long,
    do:
      gettext("At this pace {$least} runs of it take about {$count} days.",
        least: @least,
        count: days
      )

  def pace(days) when days < 730,
    do:
      gettext("At this pace {$least} runs of it take about {$count} months.",
        least: @least,
        count: round(days / 30)
      )

  def pace(days),
    do:
      gettext("At this pace {$least} runs of it take about {$count} years.",
        least: @least,
        count: round(days / 365)
      )

  ## One minute of it

  @doc """
  Reads what the runs of both versions came to and takes the version back when that does harm. When a run ended
  or a card was answered since the look before, the pages that show the share are told to count again.
  """
  @spec look(VersionShare.t()) :: :ok
  def look(%{state: :running} = share) do
    at = DateTime.utc_now()

    case share |> counts() |> harm() do
      nil -> if moved?(share), do: update(share, :moved, %{at: at}), else: :ok
      why -> update(share, :taken_back, %{why: why})
    end
  end

  def look(_ended), do: :ok

  # `updated_at` is when the look before began, or when the share did.
  defp moved?(%{version_id: id, beside_id: beside, updated_at: before} = share) do
    Run
    |> Ash.Query.filter(
      version_id in ^[id, beside] and not sandbox and inserted_at >= ^share.inserted_at and
        (finished_at > ^before or exists(waits, answered_at > ^before))
    )
    |> Ash.exists?(tenant: share.site_id, authorize?: false)
  end

  defp update(share, action, given) do
    share
    |> Ash.Changeset.for_update(action, given, tenant: share.site_id, authorize?: false)
    |> Ash.update()
    |> told()
  end

  # A person may have ended it in the meantime: then it stays as they left it.
  defp told({:ok, _share}), do: :ok
  defp told({:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{} | _]}}), do: :ok

  defp harm(%{its: %{held: held}}) when held > 0,
    do:
      plain(
        "default",
        gettext_noop(
          "A check that must hold failed in a run of it, also after its rounds to fix it."
        ),
        []
      )

  defp harm(%{its: %{wrong: wrong}}) when wrong > 1,
    do:
      plain("default", gettext_noop("People refused {$count} of its cards as wrong."),
        count: wrong
      )

  defp harm(%{its: %{failed: failed}, live: %{failed: 0}}) when failed > 0,
    do:
      plain(
        "default",
        gettext_noop("A run of it failed, and none of the live version's did in the same days."),
        []
      )

  defp harm(counts) do
    case compared(counts) do
      :worse ->
        plain(
          "default",
          gettext_noop(
            "{$good} of its {$count} runs went well, {$live} of {$of} of the live version's. That is unlikely to be luck."
          ),
          good: counts.its.well,
          count: counts.its.ended,
          live: counts.live.well,
          of: counts.live.ended
        )

      _no_harm ->
        nil
    end
  end

  @doc "A publish of the version `id` of a workflow, or of another one, ends the share that runs."
  @spec published(String.t(), String.t(), String.t()) :: :ok
  def published(workflow_id, id, site_id) do
    VersionShare
    |> Ash.Query.filter(workflow_id == ^workflow_id and state == :running)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.each(fn share ->
      ended =
        if share.version_id == id,
          do: %{state: :live},
          else: %{
            state: :over,
            why: plain("default", gettext_noop("Another version went live."), [])
          }

      share
      |> Ash.Changeset.for_update(:ended, ended, tenant: site_id, authorize?: false)
      |> Ash.update!()
    end)
  end

  ## What it came to

  @doc """
  What the runs of the version of `share` (`its`) and of the live one beside it (`live`) came to that began
  while it stood. One read of the two versions.
  """
  @spec counts(VersionShare.t()) :: %{its: count(), live: count()}
  def counts(%{version_id: id, beside_id: beside} = share) do
    since = {share.inserted_at, share.finished_at || DateTime.utc_now()}

    read =
      Version
      |> Ash.Query.filter(id in ^[id, beside])
      |> Ash.Query.select([:id])
      |> runs(:started, since, true)
      |> runs(:ended, since, ended())
      |> runs(:failed, since, expr(state == :failed))
      |> runs(:well, since, well())
      |> runs(:held, since, held())
      |> cards(:answered, since, expr(answer_kind in ^@answered))
      |> cards(:approved, since, expr(answer_kind == :approved))
      |> cards(:wrong, since, expr(answer_kind in ^@refused and reason_kind in ^@wrong))
      |> Ash.read!(tenant: share.site_id, authorize?: false)
      |> Map.new(&{&1.id, &1.calculations})

    %{its: Map.fetch!(read, id), live: Map.fetch!(read, beside)}
  end

  defp runs(query, name, {since, until}, only) do
    these =
      expr(
        version_id == parent(id) and not sandbox and inserted_at >= ^since and
          inserted_at <= ^until and ^only
      )

    Ash.Query.calculate(query, name, :integer, expr(count(Run, query: [filter: ^these])))
  end

  defp cards(query, name, {since, until}, only) do
    these =
      expr(
        run.version_id == parent(id) and not run.sandbox and run.inserted_at >= ^since and
          run.inserted_at <= ^until and kind == :decision and ^only
      )

    Ash.Query.calculate(query, name, :integer, expr(count(Wait, query: [filter: ^these])))
  end

  # A no to a card that nothing follows stops the run (`cancelled`): that is an end, a person's own stop is none.
  defp ended,
    do:
      expr(
        state in ^@ended or
          (state == :cancelled and exists(waits, answer_kind in ^@refused))
      )

  defp well,
    do:
      expr(
        state == :succeeded and
          not exists(StepCheck, run_id == parent(id) and round == 1 and status == :fail) and
          not exists(waits, answer_kind in ^@refused)
      )

  # The last round of a check that holds its step, once the run is not at work any more.
  defp held,
    do:
      expr(
        state not in ^@open and
          exists(
            StepCheck,
            run_id == parent(id) and status == :fail and when_fails == :hold and
              not exists(
                StepCheck,
                run_id == parent(run_id) and step_id == parent(step_id) and round > parent(round)
              )
          )
      )

  @doc "What `counts/1` allows to be said."
  @spec says(%{its: count(), live: count()}) :: String.t()
  def says(%{its: %{ended: 0}}), do: gettext("No run of it has ended yet.")

  def says(%{its: %{ended: ended}, live: live}) when ended < @least,
    do:
      gettext("{$count} of {$all} runs so far, too few to tell.",
        count: ended,
        all: ended + live.ended
      )

  def says(%{its: its, live: live} = counts) do
    [
      gettext(
        "{$good} of its {$count} runs went well, {$live} of {$of} of the live version's.",
        good: its.well,
        count: its.ended,
        live: live.well,
        of: live.ended
      ),
      counts |> compared() |> means(its.ended)
    ]
    |> Enum.join(" ")
  end

  @doc "What the two groups of runs say of its version: nothing before #{@least} runs of it have ended."
  @spec compared(%{its: count(), live: count()}) :: Numbers.compared()
  def compared(%{its: %{ended: ended}}) when ended < @least, do: :too_few

  def compared(%{its: its, live: live}),
    do: Numbers.apart(its.well, its.ended, live.well, live.ended)

  defp means(:better, _of), do: gettext("It is better, and that is unlikely to be luck.")
  defp means(:worse, _of), do: gettext("It is worse, and that is unlikely to be luck.")

  defp means(:looks_better, of),
    do: gettext("It looks better, but {$of} runs cannot prove it.", of: of)

  defp means(:looks_worse, of),
    do: gettext("It looks worse, but {$of} runs cannot prove it.", of: of)

  defp means(:same, _of), do: gettext("Both do as well.")
  defp means(:too_few, _of), do: gettext("The live version had too few runs to compare it with.")

  ## What a page reads

  @doc """
  What a person says yes to before the draft of `workflow` takes a share: `acts`, its steps that cannot be
  undone, `unshadowed`, the changed steps that did not run in shadow, and in how many `days` the runs come, by
  the share. At most six reads.
  """
  @spec before(Workflow.t()) :: %{
          acts: [String.t()],
          unshadowed: [String.t()],
          days: %{optional(pos_integer()) => pos_integer() | :never}
        }
  def before(workflow) do
    look = Publish.look(workflow)

    acts =
      case drafted(workflow) do
        {:ok, definition} -> definition |> Definition.dump() |> lasting(workflow.site_id)
        {:error, _errors} -> []
      end

    %{
      acts: acts,
      unshadowed: unshadowed(workflow, look.changed),
      days: workflow |> lately() |> days_by_share()
    }
  end

  defp days_by_share(runs), do: Map.new(@shares, &{&1, in_days(runs, &1)})

  @doc "Who passed the draft of `workflow` over, as it is written now; nil when nobody did. One read."
  @spec passed(Workflow.t()) :: VersionShare.t() | nil
  def passed(workflow) do
    case mark(workflow) do
      nil ->
        nil

      mark ->
        VersionShare
        |> Ash.Query.filter(
          workflow_id == ^workflow.id and state == :passed_over and mark == ^mark
        )
        |> Ash.Query.sort(inserted_at: :desc)
        |> Ash.Query.limit(1)
        |> Ash.Query.load([:by])
        |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)
    end
  end
end
