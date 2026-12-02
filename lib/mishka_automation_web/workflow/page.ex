# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Page do
  @moduledoc """
  What One workflow (#56) reads and says about its workflow, apart from how it draws it
  (`MishkaAutomationWeb.Workflow.Parts`): the one read of the page (the workflow, its newest run,
  that run's step records and the card it waits on), the lane of its steps with each step's state
  in that run, the banner of its state, and the words of its version chip.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.{Run, StepRun, StepTypes, Wait, Workflow}
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @doc """
  The workflow `id` as `actor` reads it, with everything the head, the banner and the lane draw,
  in two: the row (of any site the person may read, so a master on All sites opens it too), then
  everything else in its site: its newest run, that run's step records and the card it waits on.
  """
  @spec read(String.t(), map()) :: {:ok, Workflow.t()} | {:error, term()}
  def read(id, actor) do
    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor) do
      Ash.load(workflow, loads(), actor: actor, tenant: workflow.site_id)
    end
  end

  @doc "What `read/2` loads."
  @spec loads() :: list()
  def loads do
    step_runs =
      StepRun
      |> Ash.Query.select([:step_id, :state, :error, :inserted_at])
      |> Ash.Query.sort(inserted_at: :asc)

    cards =
      Wait
      |> Ash.Query.filter(state == :open and kind == :decision)
      |> Ash.Query.sort(inserted_at: :desc)

    [
      :shown_state,
      :actor_role,
      :run_count,
      :runs_today,
      :well_share,
      :to_do,
      :recent,
      :trigger,
      :step_count,
      site: [:name],
      project: [:name],
      owner: [:email],
      paused_by: [:email],
      live_version: [:number, :published_at, :definition],
      latest_run: [
        :number,
        :shown_state,
        :current_step_name,
        :started_by_text,
        step_runs: step_runs,
        waits: cards
      ]
    ]
  end

  @doc "Its runs on each of the last 14 days, failed apart (the Activity block), in one read."
  @spec activity(String.t(), String.t(), map()) :: {:ok, [map()]} | {:error, term()}
  def activity(id, site_id, actor) do
    with {:ok, workflow} <-
           Ash.get(Workflow, id,
             action: :read_any,
             actor: actor,
             tenant: site_id,
             load: [:runs_by_day]
           ) do
      {:ok, workflow.runs_by_day || []}
    end
  end

  @doc "Its newest `limit` runs, as the rows of Latest runs draw them."
  @spec latest_runs(String.t(), String.t(), map(), pos_integer()) ::
          {:ok, [Run.t()]} | {:error, term()}
  def latest_runs(id, site_id, actor, limit) do
    Run
    |> Ash.Query.filter(workflow_id == ^id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(limit)
    |> Ash.Query.load([:number, :shown_state, :started_by_text])
    |> Ash.read(actor: actor, tenant: site_id)
  end

  @doc """
  Its newest `limit` runs of one result of the Runs tab (`"all"`, `"run"`, `"ok"`, `"asked"`,
  `"fail"`, `"sandbox"`), as the rows draw them, and the count of each result from one grouped read.
  """
  @spec runs(String.t(), String.t(), map(), String.t(), pos_integer()) ::
          {:ok, %{runs: [Run.t()], counts: map()}} | {:error, term()}
  def runs(id, site_id, actor, result, limit) do
    opts = [actor: actor, tenant: site_id]

    with {:ok, workflow} <- Ash.get(Workflow, id, Keyword.put(opts, :load, [:run_counts])),
         {:ok, runs} <-
           Run
           |> Ash.Query.filter(workflow_id == ^id)
           |> of_result(result)
           |> Ash.Query.sort(inserted_at: :desc)
           |> Ash.Query.limit(limit)
           |> Ash.Query.load([:number, :shown_state, :started_by_text, :current_step_name])
           |> Ash.read(opts) do
      {:ok, %{runs: runs, counts: workflow.run_counts || %{}}}
    end
  end

  defp of_result(query, "run"), do: Ash.Query.filter(query, state in [:queued, :running])

  defp of_result(query, "ok"),
    do: Ash.Query.filter(query, state == :succeeded and not sandbox and not asked)

  defp of_result(query, "asked"),
    do: Ash.Query.filter(query, state == :succeeded and not sandbox and asked)

  defp of_result(query, "fail"), do: Ash.Query.filter(query, state == :failed)
  defp of_result(query, "sandbox"), do: Ash.Query.filter(query, sandbox == true)
  defp of_result(query, _all), do: query

  @doc ~s(The share of the last 20 runs that finished well, "95%", or "n/a" before one finished.)
  @spec share(map() | nil) :: String.t()
  def share(%{"finished" => finished, "well" => well}) when is_integer(finished) and finished > 0,
    do: "#{round(well / finished * 100)}%"

  def share(_recent), do: gettext("n/a")

  @doc ~s(A time in milliseconds as the pages say it: "850 ms", "12s", "2m 5s", or "n/a".)
  @spec ms(number() | nil) :: String.t()
  def ms(nil), do: gettext("n/a")
  def ms(ms) when ms < 1000, do: "#{round(ms)} ms"

  def ms(ms),
    do:
      Words.duration(%{
        inserted_at: ~U[2000-01-01 00:00:00Z],
        finished_at: DateTime.add(~U[2000-01-01 00:00:00Z], round(ms), :millisecond)
      })

  @doc "The height of a bar of `count` runs, in percent of the busiest day of `days`."
  @spec bar(integer(), [map()]) :: number()
  def bar(count, days) do
    case days |> Enum.map(& &1["runs"]) |> Enum.max(fn -> 0 end) do
      0 -> 0
      busiest -> Float.round(count / busiest * 100, 1)
    end
  end

  @doc ~s(A day of the Activity axis, "30 Oct".)
  @spec day_label(map() | nil) :: String.t()
  def day_label(%{"day" => day}) when is_binary(day) do
    case Date.from_iso8601(String.slice(day, 0, 10)) do
      {:ok, date} -> Calendar.strftime(date, "%-d %b")
      _error -> ""
    end
  end

  def day_label(_day), do: ""

  @doc ~s(The Version fact: "v14 · changed 3 h ago", or "draft · changed 5 min ago".)
  @spec version_fact(Workflow.t()) :: String.t()
  def version_fact(%{live_version: %{number: number}} = workflow),
    do:
      gettext("v%{n} · changed %{when}", n: number, when: WorkflowParts.ago(workflow.updated_at))

  def version_fact(workflow),
    do: gettext("draft · changed %{when}", when: WorkflowParts.ago(workflow.updated_at))

  @doc "Who answers its cards, as the workflow names them, or \"Nobody named yet\"."
  @spec answers(Workflow.t()) :: String.t()
  def answers(%{draft: draft}) do
    case Draft.get(draft || %{}, [
           "metadata",
           "cards",
           "answered_by"
         ]) do
      [_ | _] = people -> ngettext("One person", "%{count} people", length(people))
      _none -> gettext("As each step names them")
    end
  end

  @doc "One step over its last 20 records (the step drawer), or nil when they cannot be read."
  @spec step_numbers(Workflow.t(), String.t(), map()) :: map() | nil
  def step_numbers(workflow, step_id, actor) do
    case Ash.load(workflow, [step_numbers: %{step_id: step_id}],
           actor: actor,
           tenant: workflow.site_id
         ) do
      {:ok, loaded} -> loaded.step_numbers
      {:error, _error} -> nil
    end
  end

  @doc """
  One version for the version drawer (`"draft"` for the draft): the version with who published it,
  what it changed against the one before, and what it differs in from the live one; nil when the
  person may not read it.
  """
  @spec version(Workflow.t(), String.t(), map()) :: map() | nil
  def version(workflow, "draft", _actor) do
    live = workflow.live_version && workflow.live_version.definition

    %{
      version: nil,
      changes: VersionChanges.diff(nil, workflow.draft),
      against_live: if(live, do: VersionChanges.diff(live, workflow.draft), else: nil)
    }
  end

  def version(workflow, id, actor) do
    opts = [actor: actor, tenant: workflow.site_id, load: [:changes, published_by: [:email]]]

    case MishkaAutomation.get_version(id, opts) do
      {:ok, %{workflow_id: workflow_id} = version} when workflow_id == workflow.id ->
        %{
          version: version,
          changes: version.changes,
          against_live: against_live(workflow, version)
        }

      _other ->
        nil
    end
  end

  defp against_live(%{live_version_id: id}, %{id: id}), do: :live

  defp against_live(%{live_version: %{definition: live}}, version),
    do: VersionChanges.diff(live, version.definition)

  defp against_live(_workflow, _version), do: nil

  @doc "The steps the lane draws: the live version's, or the draft's before the first publish."
  @spec steps(Workflow.t()) :: [map()]
  def steps(%{live_version: %{definition: %{"steps" => steps}}}) when is_list(steps), do: steps
  def steps(%{draft: %{"steps" => steps}}) when is_list(steps), do: steps
  def steps(_workflow), do: []

  @doc """
  The lane: each step with its state in the newest run, `:done`, `:run`, `:wait`, `:fail`,
  `:skipped`, or, when that run did not reach it, `:todo` (`:untried` for a draft, `:paused` for a
  paused workflow).
  """
  @spec lane(Workflow.t()) :: [map()]
  def lane(workflow) do
    reached = reached(workflow.latest_run)
    rest = rest(workflow.shown_state)

    for {step, index} <- Enum.with_index(steps(workflow), 1) do
      %{
        id: step["id"],
        index: index,
        name: step["name"] || step["id"],
        type: step["type"],
        note: step["note"],
        state: Map.get(reached, step["id"], rest),
        error: error_of(workflow.latest_run, step["id"])
      }
    end
  end

  defp reached(%{step_runs: step_runs}) when is_list(step_runs),
    do: Map.new(step_runs, &{&1.step_id, step_state(&1.state)})

  defp reached(_run), do: %{}

  defp step_state(:succeeded), do: :done
  defp step_state(:running), do: :run
  defp step_state(:waiting), do: :wait
  defp step_state(:failed), do: :fail
  defp step_state(_skipped), do: :skipped

  defp rest(:draft), do: :untried
  defp rest(:paused), do: :paused
  defp rest(_state), do: :todo

  defp error_of(%{step_runs: step_runs}, id) when is_list(step_runs) do
    step_runs
    |> Enum.filter(&(&1.step_id == id and &1.state == :failed))
    |> List.last()
    |> case do
      nil -> nil
      step_run -> step_run.error
    end
  end

  defp error_of(_run, _id), do: nil

  @doc "What a step of `type` does, in its step type's own sentence."
  @spec step_summary(String.t() | nil) :: String.t()
  def step_summary(type) do
    case StepTypes.fetch(type) do
      {:ok, module} -> module.summary()
      :error -> gettext("This step type is not installed any more.")
    end
  end

  @doc "The words of a lane step's state (#56)."
  @spec lane_word(atom()) :: String.t()
  def lane_word(:done), do: gettext("Done")
  def lane_word(:run), do: gettext("Running now")
  def lane_word(:wait), do: gettext("Waits for a person")
  def lane_word(:fail), do: gettext("Failed here")
  def lane_word(:skipped), do: gettext("Skipped")
  def lane_word(:untried), do: gettext("Not tried yet")
  def lane_word(:paused), do: gettext("Paused")
  def lane_word(_todo), do: gettext("Not reached")

  @doc ~s(The version chip: "v14 live", or "never published".)
  @spec version_chip(Workflow.t()) :: String.t()
  def version_chip(%{live_version: %{number: number}}), do: gettext("v%{n} live", n: number)
  def version_chip(_workflow), do: gettext("never published")

  @doc ~s(The words of the publish button: "Publish version 1", or "Publish v15" after a live one.)
  @spec publish_label(Workflow.t()) :: String.t()
  def publish_label(%{live_version: %{number: number}}),
    do: gettext("Publish v%{n}", n: number + 1)

  def publish_label(_workflow), do: gettext("Publish version 1")

  @doc "The number the next published version gets."
  @spec next_version(Workflow.t()) :: pos_integer()
  def next_version(%{live_version: %{number: number}}), do: number + 1
  def next_version(_workflow), do: 1

  @doc "The open card the newest run waits on, or nil."
  @spec card(Workflow.t()) :: Wait.t() | nil
  def card(%{latest_run: %{waits: [card | _rest]}}), do: card
  def card(_workflow), do: nil

  @doc "What the banner of the workflow's state says (#56), as a map the page draws."
  @spec banner(Workflow.t(), map()) :: map()
  def banner(%{shown_state: :failing, latest_run: run} = workflow, _viewer) do
    step = failed_step(workflow)

    %{
      kind: :failing,
      title:
        gettext("Failing: stopped at \"%{step}\" · %{when}",
          step: step || run.current_step_name || gettext("a step"),
          when: WorkflowParts.ago(run.finished_at || run.updated_at)
        ),
      text:
        gettext("The latest run failed. Open it to see what the step read and what went wrong."),
      error: error_line(step, run.error),
      run: run
    }
  end

  def banner(%{shown_state: :waiting, latest_run: run} = workflow, _viewer) do
    card = card(workflow)
    step = run.current_step_name || gettext("a step")

    %{
      kind: :waiting,
      title: gettext("A run waits for a person at \"%{step}\"", step: step),
      text: card_text(card, step),
      until: card && card.until,
      card: card,
      run: run
    }
  end

  def banner(%{shown_state: :running, latest_run: run}, _viewer) do
    total = max(run.steps_total, 1)
    at = min(run.steps_done + 1, total)

    %{
      kind: :running,
      title:
        gettext("Run %{number} is at step %{at} of %{total}: %{step}",
          number: Words.number(run),
          at: at,
          total: total,
          step: run.current_step_name || gettext("starting")
        ),
      percent: round(run.steps_done / total * 100),
      run: run
    }
  end

  def banner(%{shown_state: :healthy} = workflow, _viewer) do
    %{
      kind: :healthy,
      title: healthy_title(workflow.latest_run),
      text:
        gettext("%{today} runs today · %{share} of the last 20 finished well",
          today: workflow.runs_today || 0,
          share: WorkflowParts.well(workflow)
        )
    }
  end

  def banner(%{shown_state: :paused} = workflow, viewer) do
    mine? = viewer && workflow.paused_by_id == viewer.id

    %{
      kind: :paused,
      title: WorkflowParts.latest_line(workflow, viewer),
      text:
        paused_reason(workflow.paused_reason, mine?) <>
          " " <>
          gettext(
            "Nothing starts until it is turned on again. Its triggers and its version stay as they are."
          )
    }
  end

  def banner(%{shown_state: :draft} = workflow, _viewer) do
    items = workflow.to_do || []
    done = Enum.count(items, & &1.done)

    %{
      kind: :draft,
      title: gettext("A draft: nothing runs yet"),
      text:
        if(done == length(items),
          do: gettext("Everything is ready. Publish it to make it live."),
          else: gettext("Finish the list, then publish it. A draft costs nothing.")
        ),
      count: gettext("%{done} of %{total} done", done: done, total: length(items)),
      items: items
    }
  end

  def banner(_workflow, _viewer), do: %{kind: :none}

  defp failed_step(workflow) do
    workflow
    |> lane()
    |> Enum.find(&(&1.state == :fail))
    |> case do
      nil -> nil
      step -> step.name
    end
  end

  defp error_line(nil, nil), do: nil
  defp error_line(nil, error), do: error
  defp error_line(step, nil), do: gettext("%{step}: The step reported an error", step: step)
  defp error_line(step, error), do: "#{step}: #{error}"

  defp card_text(%{decision: %{"prompt" => prompt}}, step) when is_binary(prompt),
    do: gettext("%{prompt} Asked by the step \"%{step}\".", prompt: sentence(prompt), step: step)

  defp card_text(_card, _step), do: gettext("A card is open.")

  # A card's title as a sentence: its own end mark, or a full stop.
  defp sentence(text) do
    text = String.trim(text)
    if String.ends_with?(text, [".", "?", "!"]), do: text, else: text <> "."
  end

  defp healthy_title(nil), do: gettext("Healthy. Published, it waits for its first run.")

  defp healthy_title(run),
    do:
      gettext("Healthy. Run %{number} finished %{when}.",
        number: Words.number(run),
        when: WorkflowParts.ago(run.finished_at || run.updated_at)
      )

  defp paused_reason(reason, true) when reason in [nil, ""], do: gettext("You paused it.")
  defp paused_reason(reason, _mine?) when reason in [nil, ""], do: gettext("No reason was given.")
  defp paused_reason(reason, _mine?), do: sentence(reason)
end
