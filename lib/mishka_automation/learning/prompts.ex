# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Prompts do
  @moduledoc """
  The versions of a step's prompt (#339), for Checks and learning.

  A workflow has versions, and there is no second kind: a prompt version is a version of the workflow in
  which what the step asks its model with changed (its type or its settings,
  `MishkaAutomation.Evals.Publish.changed/2`). It carries that version's number and holds until a later
  one changes the step again. A draft that changes the step is the newest one, not live yet, and stands
  where its examples left it (`MishkaAutomation.Evals.Publish.look/1`).

  ## Where a version stands

  | State | When |
  |---|---|
  | `:draft` | written, its examples not asked or not worth a stop |
  | `:examples` | its examples are asked now |
  | `:shadow` | it answers beside the live version now (`MishkaAutomation.Learning.Shadow`) |
  | `:stopped` | not promoted: it breaks an example that must pass, is proven worse, or its model failed Safety |
  | `:share` | it answers a share of the runs beside the live version now (`MishkaAutomation.Learning.Share`) |
  | `:taken_back` | it did, and it does no more |
  | `:live` | the runs use it |
  | `:replaced` | a later one is live |

  Everything is read as the person: whoever may not read the workflow gets nothing.
  """

  import Ash.Expr, only: [expr: 1]

  require Ash.Query
  require Ash.Sort

  alias MishkaAutomation.Evals.{Month, Provide, Publish, Trial}
  alias MishkaAutomation.Helpers.{Reads, Value}

  alias MishkaAutomation.{
    EvalCandidate,
    EvalSuite,
    Plugins,
    PromptShadow,
    Run,
    Scope,
    Version,
    VersionShare,
    Workflow
  }

  alias MishkaAutomation.Learning.{Shadow, Share}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaCmsCore.Accounts.User

  # The most workflows whose prompts are offered.
  @most 200
  # The most versions of a workflow that are looked through, the newest.
  @back 200
  @texts ~w(instructions prompt question)

  @typedoc "A step that asks a model; `id` names it in the page's address, `number` is the live version's."
  @type prompt :: %{
          id: String.t(),
          step: String.t(),
          workflow: String.t(),
          workflow_id: String.t(),
          step_id: String.t(),
          site_id: String.t(),
          number: pos_integer(),
          published_at: DateTime.t() | nil
        }

  @typedoc "What a version changed against the one before it: the lines its words gained (`:ins`) and lost (`:del`), and the settings beside them by their label."
  @type change :: %{lines: [{:ins | :del, String.t()}], others: [String.t()]}

  @typedoc "One version of a prompt, as the page draws it; `evals` is what the examples said (`MishkaAutomation.Evals.Publish.kept/2`), `shadow` its newest shadow, `share` the share of the runs it took or was passed over for, with its `counts`, `next` the number that replaced it."
  @type t :: %{
          number: pos_integer(),
          state:
            :draft | :examples | :shadow | :stopped | :share | :taken_back | :live | :replaced,
          evals: map() | nil,
          shadow: PromptShadow.t() | nil,
          share: VersionShare.t() | nil,
          counts: %{its: Share.count(), live: Share.count()} | nil,
          change: change() | nil,
          runs: non_neg_integer(),
          at: DateTime.t() | nil,
          by: User.t() | nil,
          by_id: String.t() | nil,
          next: pos_integer() | nil,
          replaced_at: DateTime.t() | nil,
          why: [String.t()]
        }

  @doc """
  The prompts of the site of `actor` they may read: each step that asks a model of the live version of a
  workflow, those of the workflow published last first, of the newest #{@most} workflows. One query.
  """
  @spec prompts(map()) :: [prompt()]
  def prompts(%{site_id: site_id} = actor) when is_binary(site_id),
    do: Workflow |> asked(actor) |> newest(@most, 0)

  @doc """
  The prompts of every site, for a master on All sites: those of the page `page` of `size` workflows, the one
  published last first, that have each word of `q` in their name or in the name of a step, and how many
  workflows there are. Two queries.
  """
  @spec every(map(), String.t() | nil, pos_integer(), pos_integer()) ::
          {[prompt()], non_neg_integer()}
  def every(%{site_id: nil} = actor, q, page, size) do
    found = Workflow |> Reads.every_site() |> asked(actor) |> Reads.words(q, &named/2)
    {newest(found, size, (page - 1) * size), Ash.count!(found)}
  end

  @doc "Who `actor` is on the site of the prompt `id`, whatever site a master picked; nil for one they can't read. One query for a master, none for anybody else."
  @spec there(String.t(), map()) :: map() | nil
  def there(id, actor) do
    case {Scope.everywhere(actor), id} do
      {%{site_id: nil} = everyone, <<workflow_id::binary-size(36), ":", _step::binary>>} ->
        with {:ok, workflow_id} <- Ecto.UUID.cast(workflow_id),
             %{site_id: site_id} <- of_any_site(workflow_id, everyone) do
          Scope.at(actor, site_id)
        else
          _gone -> nil
        end

      {%{site_id: nil}, _other_words} ->
        nil

      _of_a_site ->
        actor
    end
  end

  defp of_any_site(id, everyone) do
    Workflow
    |> Reads.every_site()
    |> Ash.Query.for_read(:read, %{}, actor: everyone)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read_one!()
  end

  # The workflows whose live version asks a model.
  defp asked(workflows, %{site_id: site_id} = actor) do
    workflows
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(listed and state != :archived and live_version.ai_step_count > 0)
  end

  defp named(word, query) do
    like = "%" <> Value.escape_like(word) <> "%"

    Ash.Query.filter(
      query,
      ilike(name, ^like) or
        fragment(
          "EXISTS (SELECT 1 FROM jsonb_array_elements(?->'steps') AS step WHERE step->>'name' ILIKE ?)",
          live_version.definition,
          ^like
        )
    )
  end

  defp newest(workflows, limit, offset) do
    live =
      Version
      |> Ash.Query.select([:id, :number, :published_at])
      |> Ash.Query.calculate(:asking, :map, asking(Provide.step_types()))

    workflows
    |> Ash.Query.select([:id, :name, :site_id])
    |> Ash.Query.sort([{Ash.Sort.expr_sort(live_version.published_at), :desc}, id: :asc])
    |> Ash.Query.limit(limit)
    |> Ash.Query.offset(offset)
    |> Ash.Query.load(live_version: live)
    |> Ash.read!()
    |> Enum.flat_map(&steps/1)
  end

  defp asking(types),
    do:
      expr(
        fragment(
          "(SELECT jsonb_build_object('steps', coalesce(jsonb_agg(jsonb_build_object('id', step->>'id', 'name', step->>'name')), '[]')) FROM jsonb_array_elements(?->'steps') AS step WHERE step->>'type' = ANY(?))",
          definition,
          type(^types, {:array, :string})
        )
      )

  defp steps(%{live_version: live} = workflow) do
    for step <- live.calculations.asking["steps"] do
      %{
        id: workflow.id <> ":" <> step["id"],
        step: step["name"] || step["id"],
        workflow: workflow.name,
        workflow_id: workflow.id,
        step_id: step["id"],
        site_id: workflow.site_id,
        number: live.number,
        published_at: live.published_at
      }
    end
  end

  @doc """
  The suite with the examples of a prompt's workflow, with how many it has and how many are held back, for
  an `actor` who may read Evals; nil without one. Its `tried_on` says how many came from what a check
  found or a person refused (`met`), how many runs wait to be read (`waiting`), and what evals `spent`
  this month of their `limit`. Three queries.
  """
  @spec suite(prompt(), map()) :: map() | nil
  def suite(%{workflow_id: id}, %{site_id: site_id} = actor) do
    EvalSuite
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(workflow_id == ^id and kind == :workflow)
    |> Ash.Query.select([:id, :runs_on])
    |> Ash.Query.load([:cases_count, :worn_count])
    |> Ash.Query.aggregate(:held, :count, :cases, query: [filter: expr(held)])
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
    |> tried_on(actor)
  end

  defp tried_on(nil, _actor), do: nil

  defp tried_on(%{id: id} = suite, %{site_id: site_id} = actor) do
    counts =
      EvalCandidate
      |> Ash.Query.filter(suite_id == ^id)
      |> Ash.aggregate!(
        [
          {:waiting, :count, query: Ash.Query.filter(EvalCandidate, state == :waiting)},
          {:met, :count,
           query:
             Ash.Query.filter(
               EvalCandidate,
               not is_nil(case_id) and why in [:check, :rejected, :changes]
             )}
        ],
        actor: actor,
        tenant: site_id
      )

    spent = %{spent: Month.spent(site_id), limit: SiteLimits.eval_month(site_id)}
    Map.put(suite, :tried_on, Map.merge(counts, spent))
  end

  @doc "Whether the workflow `id` has an example that could say how a prompt of it does."
  @spec examples?(String.t(), String.t()) :: boolean()
  def examples?(id, site_id) do
    EvalSuite
    |> Ash.Query.filter(workflow_id == ^id and kind == :workflow and cases_count > 0)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  @doc "The workflow of a prompt with its live version, read as `actor`."
  @spec workflow(prompt(), map()) :: Workflow.t() | nil
  def workflow(%{workflow_id: id}, %{site_id: site_id} = actor) do
    Workflow
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(id == ^id and not is_nil(live_version_id))
    |> Ash.Query.load(:live_version)
    |> Ash.read_one!()
  end

  @doc "Whether `actor` may change the draft of `workflow`, and so run it in shadow."
  @spec edits?(Workflow.t(), map()) :: boolean()
  def edits?(workflow, actor),
    do:
      Ash.can?({workflow, :save_draft, %{draft: workflow.draft}}, actor, tenant: workflow.site_id)

  @doc "Whether `actor` may publish `workflow`, and so let its draft take a share of the runs."
  @spec publishes?(Workflow.t(), map()) :: boolean()
  def publishes?(workflow, actor),
    do: Ash.can?({workflow, :publish, %{}}, actor, tenant: workflow.site_id)

  @doc """
  The versions of the prompt of the step `step_id` of `workflow` (`workflow/2`), the newest first, at most
  `limit`, and whether there are more. The runs of a version are counted for those answered alone.
  """
  @spec versions(Workflow.t(), String.t(), pos_integer()) :: {[t()], boolean()}
  def versions(workflow, step_id, limit) do
    made = published(workflow, step_id)
    {tries, lived} = Enum.split_with(made, & &1.candidate)
    tried = tries(tries, lived)
    next = if(made == [], do: 1, else: List.last(made).number + 1)

    all =
      draft(workflow, step_id, next, tried) ++
        Enum.sort_by(tried ++ held(lived, workflow.live_version_id), & &1.number, :desc)

    {all
     |> Enum.take(limit)
     |> shadowed(workflow)
     |> counted(workflow.site_id)
     |> Enum.map(&compared/1), length(all) > limit}
  end

  ## The published ones

  defp published(workflow, step_id) do
    Version
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.select([:id, :number, :evals, :published_at, :published_by_id, :candidate])
    |> Ash.Query.calculate(:step, :map, step_of(step_id))
    |> Ash.Query.load(
      published_by: Ash.Query.select(User, [:id, :email, :name]),
      share: [ended_by: Ash.Query.select(User, [:id, :email, :name])]
    )
    |> Ash.Query.sort(number: :desc)
    |> Ash.Query.limit(@back)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
    |> Enum.reverse()
  end

  defp step_of(step_id),
    do:
      expr(
        fragment(
          "(SELECT step FROM jsonb_array_elements(?->'steps') AS step WHERE step->>'id' = ? LIMIT 1)",
          definition,
          ^step_id
        )
      )

  # One prompt version is the run of workflow versions that ask alike, named by its first.
  defp held(versions, live_id) do
    versions
    |> Enum.chunk_by(&asks(&1.calculations.step))
    |> Enum.reject(&is_nil(hd(&1).calculations.step))
    |> then(&Enum.zip([[nil | &1], &1, Enum.drop(&1, 1) ++ [nil]]))
    |> Enum.map(fn {before, now, next} -> shaped(now, before, next, live_id) end)
    |> Enum.reverse()
  end

  defp shaped([first | _same] = now, before, next, live_id) do
    %{
      number: first.number,
      state: if(Enum.any?(now, &(&1.id == live_id)), do: :live, else: :replaced),
      evals: now |> Enum.reverse() |> Enum.find_value(&tried(&1.evals)),
      asks: first.calculations.step,
      change: before && change(hd(before).calculations.step, first.calculations.step),
      ids: Enum.map(now, & &1.id),
      runs: 0,
      at: first.published_at,
      by: first.published_by,
      by_id: first.published_by_id,
      next: next && hd(next).number,
      replaced_at: next && hd(next).published_at,
      why: [],
      share: first.share
    }
  end

  ## Those with a share of the runs

  # A version that was never live, when it asks the step something else than the live one before it.
  defp tries(tries, lived) do
    for version <- tries,
        step = version.calculations.step,
        before = lived |> Enum.filter(&(&1.number < version.number)) |> List.last(),
        step != nil and before != nil,
        asks(step) != asks(before.calculations.step) do
      %{
        number: version.number,
        state: if(match?(%{state: :running}, version.share), do: :share, else: :taken_back),
        evals: tried(version.evals),
        asks: step,
        change: change(before.calculations.step, step),
        ids: [version.id],
        runs: 0,
        at: version.published_at,
        by: version.published_by,
        by_id: version.published_by_id,
        next: nil,
        replaced_at: nil,
        why: [],
        share: version.share
      }
    end
  end

  defp compared(%{share: %{version_id: id} = share} = prompt) when is_binary(id),
    do: Map.put(prompt, :counts, Share.counts(share))

  defp compared(prompt), do: Map.put(prompt, :counts, nil)

  defp tried(%{"cases" => cases} = evals) when cases > 0, do: evals
  defp tried(_not_tried), do: nil

  defp asks(nil), do: nil
  defp asks(step), do: {step["type"], step["settings"]}

  ## The draft

  # A draft whose words take a share of the runs now is that version.
  defp draft(%{live_version: live} = workflow, step_id, next, tried) do
    look = Publish.look(workflow)
    now = for %{state: :share, asks: step} <- tried, do: asks(step)

    case Enum.any?(look.changed, &(&1.id == step_id)) and drafted(workflow, step_id, now) do
      %{} = step ->
        [
          %{
            number: next,
            state: stands(look),
            evals: look |> Publish.kept(%{}) |> tried(),
            asks: step,
            change: change(step(live.definition, step_id), step),
            ids: [],
            runs: 0,
            at: workflow.updated_at,
            by: nil,
            by_id: nil,
            next: nil,
            replaced_at: nil,
            why: look.why,
            share: Share.passed(workflow)
          }
        ]

      _the_step_is_as_it_was ->
        []
    end
  end

  defp drafted(workflow, step_id, now) do
    with {:ok, definition} <-
           Draft.definition(workflow.draft, workflow.site_id, step_retries: workflow.step_retries),
         step = definition |> Definition.dump() |> step(step_id),
         false <- asks(step) in now,
         do: step
  end

  defp step(definition, id), do: Enum.find(definition["steps"] || [], &(&1["id"] == id))

  # Read as if the suite stopped a publish: one set to warn alone lets it go on, and it is worse all the same.
  defp stands(%{state: :unsafe}), do: :stopped

  defp stands(%{state: :tried, run: run}) do
    case Publish.verdict(run, %{stops: :publish}) do
      {:stop, _why} -> :stopped
      _open -> :draft
    end
  end

  defp stands(%{state: state}) when state in [:waits, :running], do: :examples
  defp stands(_look), do: :draft

  ## What a version changed

  @doc "What the step `now` asks its model with that `before` did not (two steps of a definition)."
  @spec change(map() | nil, map()) :: change()
  def change(nil, now), do: change(%{"type" => now["type"], "settings" => %{}}, now)

  def change(before, now) do
    {old, new} = {before["settings"] || %{}, now["settings"] || %{}}
    lines = Enum.flat_map(@texts, &lines(old[&1], new[&1]))

    others =
      for key <- Enum.uniq(Map.keys(old) ++ Map.keys(new)) -- @texts,
          old[key] != new[key],
          do: label(now["type"], key)

    %{lines: lines, others: others |> Enum.uniq() |> Enum.sort()}
  end

  @doc "The lines a text gained and lost, in their order."
  @spec lines(String.t() | nil, String.t() | nil) :: [{:ins | :del, String.t()}]
  def lines(same, same), do: []

  def lines(before, now) do
    for {mark, lines} <- List.myers_difference(split(before), split(now)),
        mark != :eq,
        line <- lines,
        String.trim(line) != "",
        do: {mark, line}
  end

  defp split(text) when is_binary(text), do: String.split(text, "\n")
  defp split(_none), do: []

  defp label(type, key) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :labels, 0),
         {_key, label} <- Enum.find(module.labels(), &(to_string(elem(&1, 0)) == key)) do
      label
    else
      _none -> key
    end
  end

  ## In shadow

  # The draft's own stands beside the version that is live now; one beside an older one is over.
  defp shadowed(prompts, workflow) do
    shadows = Shadow.of(workflow, Enum.map(prompts, & &1.asks))

    Enum.map(prompts, fn %{asks: step, state: state} = prompt ->
      shadow = shadows[{step["id"], Trial.mark(step)}]
      published? = state not in [:draft, :examples, :stopped]
      now = if published? or beside?(shadow, workflow), do: shadow

      prompt
      |> Map.delete(:asks)
      |> Map.merge(%{shadow: now, state: moved(state, now)})
    end)
  end

  defp beside?(nil, _workflow), do: false
  defp beside?(shadow, workflow), do: shadow.version_id == workflow.live_version_id

  defp moved(:draft, %{state: :running}), do: :shadow
  defp moved(state, _shadow), do: state

  ## How many runs used it

  defp counted(prompts, site_id) do
    ids = Enum.flat_map(prompts, & &1.ids)
    runs = runs(ids, site_id)

    Enum.map(prompts, fn prompt ->
      %{ids: ids} = prompt
      prompt |> Map.delete(:ids) |> Map.put(:runs, Enum.sum_by(ids, &runs[&1]))
    end)
  end

  defp runs([], _site_id), do: %{}

  defp runs(ids, site_id) do
    Version
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id])
    |> Ash.Query.calculate(
      :runs,
      :integer,
      expr(count(Run, query: [filter: expr(version_id == parent(id) and not sandbox)]))
    )
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, &1.calculations.runs || 0})
  end
end
