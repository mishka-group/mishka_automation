# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Trial do
  @moduledoc """
  Runs an example of a workflow's suite as a safe trial (#330): the workflow is run from the
  example's start and what each of its steps handed on is read; nothing it would change is changed.

    * `copy/3` makes the workflow the trials of one suite run walk: a hidden copy of the tested one
      (`MishkaAutomation.Workflow :create_ask`), in its project. So no list, count, log, trigger or
      proof of trust of the tested workflow ever holds a trial. It is swept with what is left of its
      runs a day later.
    * `run/3` starts one trial (`MishkaAutomation.Run :try_example`), waits for its end on its own
      topic, reads what it did and deletes it, its Durable records first. The engine decides what
      each step does (`MishkaAutomation.Engine.Trial`).
    * `reads/2` names the steps whose answer an example keeps: the ones that read outside the
      workflow. A try that read one hands its answer back (`kept`), the example keeps it, and the
      tries after it are given it, so every try grades the same thing and nothing outside is asked
      twice. An answer is kept for the step as it was written and the start it was read for
      (`marks/2`): another address is read again. What is kept has the private shapes in it written over
      (`MishkaAutomation.Knowledge.Enricher.PrivateShapes.written_over/1`).
    * An agent step asks its model on every try, so what is kept of it is each answer its tools read, by the
      tool and what it was asked (`read_key/2`): a try that asks the same is told the same, whatever model
      asks, and one that asks something else reads it.

  ## What a try answers

  `{:ok, tried}`, where `tried.data` is what the checks read:

      %{
        "ended" => "succeeded",
        "steps" => %{
          "write" => %{"name" => "Write", "type" => "ai.extract", "outcome" => "ok", "output" => %{"title" => "…"}},
          "post" => %{"name" => "Post", "type" => "tool.call", "outcome" => "ok", "changes" => true,
                      "would" => %{…}, "dry_check" => %{"answer" => "accepts", "said" => "…"}, "output" => %{…}},
          "ask" => %{"name" => "Agent", "type" => "ai.agent", "outcome" => "ok", "output" => %{…},
                     "calls" => [%{"tool" => "runs.start", "came" => "asked", …}]}
        }
      }

  The `"calls"` of a step with tools are `MishkaAutomation.Evals.Calls`.

  A step that ran more than once is read as it ended last. A run that failed has
  `"failed" => %{"step", "name", "said"}` too. `cost` is the sum of the usage rows of the run, so it is
  what Spend shows, and `unpriced` is true when a call of it has no full price, so the sum is less than
  it cost. `open` is true when a call was sent and ended before it answered (`MishkaAutomation.Spend.Cut`),
  so nobody says what it cost. `asked` says whether a model was asked, or turned the request down.

  `{:no_result, sentence, spent}`, with the `cost`, `unpriced` and `open` of what was asked until then, when the model could not be asked, or the time ended: a step that failed with
  no usage row, unless it says itself that the same try would only fail again (`final` of its
  `MishkaAutomation.StepRun`: its question was empty, its provider turned the request down), which is
  the work's own failure and is judged. `{:stop, sentence}` when a budget holds the site's calls, so no
  other example can be asked either (`MishkaAutomation.Spend.Gate.holds_all?/1`); a limit of what one run
  may spend is the work's own failure.

  ## Telemetry

  `[:mishka_cms, :automation_evals, :trial]` as a trial is started, metadata `:site_id`,
  `:workflow_id` (the tested one) and `:run_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.{DurableCleanup, Trial}
  alias MishkaAutomation.Evals.{Calls, Kept}
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes
  alias MishkaAutomation.{Plugins, Run, StepRun, Tools, Topics, Usage, Workflow}
  alias MishkaAutomation.Spend.{Cut, Gate}
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @event [:mishka_cms, :automation_evals, :trial]
  @ended [:succeeded, :failed, :cancelled]
  # What a step adds to its own output in the sandbox; a check reads it beside the output.
  # How the mark of an agent step starts, whose tools' answers are kept and not its own.
  @told "tools:"
  @beside ~w(recorded would dry_check sample answered_by)

  @typedoc "One try: what the checks read, its cost, whether a model was asked and what an example keeps."
  @type tried :: %{
          data: map(),
          cost: Decimal.t() | nil,
          unpriced: boolean(),
          open: boolean(),
          asked: boolean(),
          kept: %{optional(String.t()) => map()}
        }

  @doc "The telemetry event of a trial that starts."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "The hidden copy of `workflow` its trials run, made of `draft`."
  @spec copy(Workflow.t(), map(), String.t()) :: {:ok, Workflow.t()} | {:error, term()}
  def copy(workflow, draft, name) do
    Workflow
    |> Ash.Changeset.for_create(
      :create_ask,
      %{
        name: name,
        draft: draft,
        project_id: workflow.project_id,
        step_retries: workflow.step_retries
      },
      tenant: workflow.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  @doc """
  The steps of `definition` whose answer an example keeps, each with its `mark/1`. It asks what each
  step's own type says, and one query for a tool of an outside server.
  """
  @spec reads(Definition.t(), String.t()) :: %{optional(String.t()) => String.t()}
  def reads(definition, site_id) do
    for step <- Definition.dump(definition)["steps"],
        mark = named(step, site_id),
        into: %{},
        do: {step["id"], mark}
  end

  # A step with a model and tools that read keeps what they read, whatever model asks them.
  defp named(%{"settings" => settings} = step, site_id) do
    cond do
      Trial.reads?(step, site_id) ->
        mark(step)

      model?(step["type"]) and Enum.any?(Use.tools_of(step), &tool_reads?(&1, site_id)) ->
        @told <> mark(%{step | "settings" => Map.drop(settings, ~w(model_id job effort))})

      true ->
        nil
    end
  end

  defp named(_step, _site_id), do: nil

  defp tool_reads?(name, site_id), do: Tools.effect(Tools.of(name, site_id)) == :none

  @doc "What an agent's kept read is found by: the `tool` and the `arguments` it was asked with."
  @spec read_key(String.t(), map()) :: String.t()
  def read_key(tool, arguments),
    do: "#{tool}-#{:erlang.phash2(Kept.plain(arguments || %{}), 4_294_967_296)}"

  @doc "The answers among `kept` (`answers/2`) that stand for their step; an agent's reads do not."
  @spec pages(map()) :: map()
  def pages(kept), do: Map.reject(kept, fn {_id, answer} -> is_map_key(answer, "reads") end)

  @doc "Whether `mark` (`reads/2`) names an agent step, whose tools' answers are kept and not its own."
  @spec told?(String.t()) :: boolean()
  def told?(mark), do: String.starts_with?(mark, @told)

  @doc "How many outside pages of `marks` no answer of `kept` (`answers/2`) holds yet."
  @spec unread(map(), map()) :: non_neg_integer()
  def unread(marks, kept),
    do:
      Enum.count(marks, fn {id, mark} ->
        not told?(mark) and not is_map_key(kept, id)
      end)

  @doc "What names a step as it is written now: its type and its settings."
  @spec mark(map()) :: String.t()
  def mark(%{"type" => type} = step),
    do: Base.encode16(:crypto.hash(:sha256, :erlang.term_to_binary({type, step["settings"]})))

  @doc """
  What an example with `input` keeps the answers of `reads` under: the step as it is written and the
  start it was read for, so another start or another step reads again.
  """
  @spec marks(%{optional(String.t()) => String.t()}, map()) :: %{
          optional(String.t()) => String.t()
        }
  def marks(reads, input) do
    from = :erlang.phash2({input["start"], input["start_key"], input["given"]}, 4_294_967_296)

    for {id, mark} <- reads,
        not is_map_key(input["given"] || %{}, id),
        into: %{},
        do: {id, "#{mark}-#{from}"}
  end

  @doc """
  Runs one trial in `copy` with the `input` of an example (`"start"`, the workflow's input,
  `"start_key"` and `"given"`, the answers of steps it does not run).

  Options: `:trial_of` (the tested workflow's id), `:actor` (who it acts for), `:seconds`, `:kept`
  (the answers the example keeps) and `:reads` (`reads/2`).
  """
  @spec run(Workflow.t(), map(), keyword()) ::
          {:ok, tried()} | {:no_result, String.t(), map()} | {:stop, String.t()}
  def run(copy, input, opts) do
    opts = Keyword.update(opts, :reads, %{}, &marks(&1, input))

    case start(copy, input, opts) do
      {:ok, run} ->
        run.id |> follow(run.trial_of_id, run.site_id, opts[:seconds]) |> read(opts)

      {:error, error} ->
        {:no_result, said(error), %{}}
    end
  end

  @doc """
  Says that a trial of the workflow `tested_id` started as the run `run_id` of `site_id`, waits at most
  `seconds` for its end and answers the run as it is then.
  """
  @spec follow(String.t(), String.t() | nil, String.t(), pos_integer()) :: Run.t()
  def follow(run_id, tested_id, site_id, seconds) do
    :telemetry.execute(@event, %{count: 1}, %{
      site_id: site_id,
      workflow_id: tested_id,
      run_id: run_id
    })

    awaited(%{id: run_id, site_id: site_id}, seconds)
  end

  defp start(copy, input, opts) do
    Run
    |> Ash.Changeset.for_create(
      :try_example,
      %{
        workflow_id: copy.id,
        trial_of_id: opts[:trial_of],
        input: input["start"] || %{},
        start_key: input["start_key"],
        stand_ins: Map.merge(answers(opts[:kept] || %{}, opts[:reads]), input["given"] || %{}),
        seconds: opts[:seconds]
      },
      tenant: copy.site_id,
      actor: opts[:actor],
      authorize?: false
    )
    |> Ash.create()
  end

  @doc "The kept answers that still fit: those `marks/2` names."
  @spec answers(map(), map()) :: map()
  def answers(kept, marks) do
    for {id, %{"mark" => mark} = answer} <- kept,
        marks[id] == mark,
        into: %{},
        do: {id, Map.take(answer, ["outcome", "output", "mode", "reads"])}
  end

  # The run's topic is followed before the run is read, so an end between the two is not missed.
  defp awaited(run, seconds) do
    [topic | _others] = Topics.run(run.id)
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    until = System.monotonic_time(:millisecond) + :timer.seconds(seconds)
    ended = run |> reread() |> ended(topic, until)
    :ok = Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, topic)
    ended
  end

  defp ended(%{state: state} = run, _topic, _until) when state in @ended, do: run

  defp ended(run, topic, until) do
    receive do
      %Phoenix.Socket.Broadcast{topic: ^topic} -> run |> reread() |> ended(topic, until)
    after
      max(until - System.monotonic_time(:millisecond), 0) -> run
    end
  end

  defp reread(run), do: Ash.get!(Run, run.id, tenant: run.site_id, authorize?: false)

  defp read(run, opts) do
    steps = steps(run)
    usage = usage(run)
    answer = answered(run, steps, usage, opts)
    :ok = removed(run, steps)
    answer
  end

  defp steps(run) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp usage(run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.select([:step_run_id, :key, :cost, :cost_from, :refused])
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp answered(%{state: state}, steps, usage, opts) when state not in @ended do
    sentence =
      plain("default", gettext_noop("It took longer than its {$seconds} seconds."),
        seconds: opts[:seconds]
      )

    asking? = Enum.any?(steps, &(&1.state == :running and model?(&1.type)))
    {:no_result, sentence, usage |> spent() |> Map.update!(:open, &(&1 or asking?))}
  end

  defp answered(run, steps, usage, opts) do
    failed = run.state != :succeeded && Enum.find(Enum.reverse(steps), &(&1.state == :failed))

    cond do
      failed && Gate.holds_all?(failed) -> {:stop, failed.error}
      failed && unasked?(failed, usage) -> {:no_result, failed.error || run.error, spent(usage)}
      true -> {:ok, tried(run, steps, usage, failed || nil, opts)}
    end
  end

  # A step with a model that failed before any model answered: the provider's trouble, unless the step
  # says that the same try would only fail again (a question left empty, a request turned down).
  defp unasked?(step, usage),
    do:
      model?(step.type) and not turned_down?(step) and
        not Enum.any?(usage, &(&1.step_run_id == step.id and not cut?(&1)))

  defp turned_down?(%{final: true, type: type}), do: model?(type)
  defp turned_down?(_other), do: false

  defp model?(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind in [:ai, :agent]
      :error -> false
    end
  end

  defp tried(run, steps, usage, failed, opts) do
    written = (run.definition || %{})["steps"] || []
    {calls, reads} = Calls.with_reads(run, written)
    data = run |> seen(steps, written, failed) |> with_calls(calls)

    %{
      data:
        if(run.state == :succeeded,
          do: data,
          else: Map.put_new(data, "failed", why(run, nil, %{}))
        ),
      asked: usage != [] or turned_down?(failed),
      kept: steps |> Map.new(&{&1.step_id, &1}) |> kept(opts) |> Map.merge(told(reads, opts))
    }
    |> Map.merge(spent(usage))
  end

  defp with_calls(data, calls) do
    Enum.reduce(calls, data, fn {id, made}, data ->
      if data["steps"][id],
        do: put_in(data, ["steps", id, "calls"], made),
        else: data
    end)
  end

  @doc """
  What the checks read of `run`: its `steps` (its step runs, the oldest first), each under the name
  it has in `written`, the steps of its definition. `failed` is the step it stopped at.
  """
  @spec seen(Run.t(), [StepRun.t()], [map()], StepRun.t() | nil) :: map()
  def seen(run, steps, written, failed) do
    written = Map.new(written, &{&1["id"], &1})
    names = Map.new(written, fn {id, step} -> {id, step["name"] || id} end)

    data = %{
      "ended" => to_string(run.state),
      "steps" =>
        Map.new(steps, fn %{step_id: id} = step ->
          {id, step_read(step, names[id] || id, written[id])}
        end)
    }

    if failed || run.state == :failed,
      do: Map.put(data, "failed", why(run, failed, names)),
      else: data
  end

  @doc """
  What a check reads of the step `step` (its `type`, `outcome` and `output`), named `name` and
  `written` so in its workflow, of a trial and of a live step (`MishkaAutomation.Engine.StepChecks`).
  """
  @spec step_read(map(), String.t() | nil, map() | nil) :: map()
  def step_read(step, name, written) do
    output = step.output || %{}

    %{
      "name" => name,
      "type" => step.type,
      "outcome" => step.outcome,
      "output" => Map.drop(output, @beside),
      "shape" => shape(step.type, written)
    }
    |> Map.merge(Map.take(output, ["would", "dry_check"]))
    |> then(&if(is_map_key(output, "would"), do: Map.put(&1, "changes", true), else: &1))
  end

  # The fields its author named, each with its kind (`rule.shape`).
  defp shape(type, written) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :outputs_of, 1),
         [_entry | _rest] = entries <- module.outputs_of((written || %{})["settings"] || %{}) do
      Enum.map(entries, &%{"name" => &1.name, "kind" => &1.kind})
    else
      _none -> nil
    end
  end

  defp why(run, nil, _names), do: %{"step" => nil, "name" => nil, "said" => run.error}

  defp why(run, step, names),
    do: %{
      "step" => step.step_id,
      "name" => names[step.step_id] || step.step_id,
      "said" => step.error || run.error
    }

  # A call that was cut keeps a row that says its cost is not known; that is no word on the model's price.
  @doc "What the usage rows `usage` of a run say it spent: its `cost`, and whether it is `unpriced` or `open`."
  @spec spent([MishkaAutomation.Usage.t()]) :: %{
          cost: Decimal.t() | nil,
          unpriced: boolean(),
          open: boolean()
        }
  def spent(usage) do
    {cut, whole} = Enum.split_with(usage, &cut?/1)

    %{
      cost: cost(usage),
      unpriced: Enum.any?(whole, &(&1.cost_from in [:none, :partial])),
      open: cut != []
    }
  end

  defp cut?(%{key: key}), do: String.contains?(key, Cut.suffix())

  defp cost([]), do: nil

  defp cost(usage) do
    case Enum.reject(usage, &(&1.cost_from == :none)) do
      [] -> nil
      priced -> priced |> Enum.map(& &1.cost) |> Enum.reduce(&Decimal.add/2)
    end
  end

  # The answer of each outside step that ran in this try, as the example keeps it.
  defp kept(steps, opts) do
    given = answers(opts[:kept] || %{}, opts[:reads])

    for {id, mark} <- opts[:reads],
        not told?(mark),
        not is_map_key(given, id),
        %{state: :succeeded, outcome: outcome, output: output} <- [steps[id]],
        is_nil((output || %{})["answered_by"]),
        into: %{} do
      {id,
       %{
         "mark" => mark,
         "outcome" => outcome,
         "output" => (output || %{}) |> Kept.plain() |> cleaned(),
         "at" => DateTime.to_iso8601(DateTime.utc_now())
       }}
    end
  end

  # What the tools of each agent step read in this try, with what the example held of it before.
  defp told(reads, opts) do
    given = answers(opts[:kept] || %{}, opts[:reads])

    for {id, @told <> _rest = mark} <- opts[:reads], into: %{} do
      read =
        for {tool, arguments, text} <- reads[id] || [],
            into: %{},
            do: {read_key(tool, arguments), cleaned(text)}

      before = get_in(given, [id, "reads"]) || %{}

      {id,
       %{
         "mark" => mark,
         "mode" => "run",
         "reads" => Map.merge(read, before),
         "at" => DateTime.to_iso8601(DateTime.utc_now())
       }}
    end
  end

  @doc "`value` with every private shape in its texts written over, as an example keeps it."
  @spec cleaned(term()) :: term()
  def cleaned(value) when is_binary(value), do: PrivateShapes.written_over(value)
  def cleaned(value) when is_list(value), do: Enum.map(value, &cleaned/1)

  def cleaned(value) when is_map(value),
    do: Map.new(value, fn {name, value} -> {name, cleaned(value)} end)

  def cleaned(value), do: value

  # The Durable records first: they do not go with the row.
  defp removed(run, steps) do
    DurableCleanup.delete(run, Enum.flat_map(steps, &DurableCleanup.ids/1))

    Ash.destroy!(run, action: :drop_with_workflow, authorize?: false, tenant: run.site_id)
  end

  defp said(error) do
    error
    |> Ash.Error.to_error_class()
    |> MishkaGervaz.Errors.extract_error_message(Run)
  end

  @doc """
  What a workflow's suite tests of it: the live version's draft and `{:version, id}`, or its draft
  when it was never published or `for` names it (`%{"draft" => true}`).
  """
  @spec tested(Workflow.t(), map()) :: {map(), {:version, String.t()} | {:draft, map()}}
  def tested(%{live_version: %{id: id, definition: definition}}, asked)
      when not is_map_key(asked, "draft"),
      do: {Draft.of(definition), {:version, id}}

  def tested(%{draft: draft}, _asked), do: {draft, {:draft, draft}}
end
