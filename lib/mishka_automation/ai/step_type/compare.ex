# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Compare do
  @moduledoc """
  Compare models (`ai.compare`, #261): the same prompt to two or three models at once, then a
  judge on another model (the site's `judge` job, `MishkaAutomation.AI.Judge`) picks the best and
  ranks them.

  It runs in two calls of the step (a checkpoint, ADR 0006), each its own Durable execution:

    1. **The candidates.** Before any call, the judge is checked against the candidates
       (`MishkaAutomation.AI.Judge.apart/2`): when the judge's model, or its fallback, is one a
       candidate uses, the step goes on as `refused` with the sentence, and nothing is called;
       with no model for the judge it goes on as `unknown`. Then the candidates are asked at the
       same time (`Task.async_stream/3`), each through `MishkaAutomation.AI.Call` (so each is
       gated by the budget gate and keeps its own usage row, key `run:step:visit:attempt:<n>:call`, the
       candidate's place as its turn, spaced by the turns a skill's reads may take,
       `MishkaAutomation.AI.Skills.turns/1`). Their answers are handed back as the step's checkpoint,
       which its step run keeps: a crash after this call reads them, and no candidate is asked
       or billed twice.
    2. **The judge.** The answers that came back are shown as A, B, C in a shuffled order that
       is the same for one step run (`Judge.order/2`, kept in the checkpoint), named by model
       only when `judge_sees_models` is on. The judge's verdict is typed (`Judge.Verdict`); one
       that does not fit is asked once more, then the step goes on as `unknown`.

  A candidate whose provider asked to slow down is not a failed one: the answers so far are the
  step's checkpoint, the step waits on a timer (the longest the providers asked), and the wake
  asks only the candidates that waited, at their own places, so no answer is asked or billed
  twice; one that asks to slow down again is left out. A candidate, or a judge, a budget holds is
  not a failed one either: the step waits for room the same way, as often as it is held (#287).
  The skill files a candidate read before the slow-down are kept with it (`so_far`, `MishkaAutomation.AI.Skills.ask/3`), so it goes on
  from the turn that was slowed down and no read is billed twice; the judge's first verdict,
  when it did not fit and its second ask was slowed down, is kept the same way (`judge`). The
  woken piece asks in turns of its own, after every turn the first piece may take, so no two
  calls share a usage row's key. A candidate that is refused, fails or does not
  answer in time is left out and named (`left_out`); with one answer left there is nothing to
  compare and it wins without a judge (`judged: false`); with none the step is `refused` when
  every candidate refused, held when a call was stopped for good (a provider whose cap stops its
  steps), and fails otherwise. A judge that refuses (after its own fallback, when it has one), errs or asks to slow down twice ends as
  `unknown`, never a guess, and never a retry that would bill the candidates again. A judge
  whose answer came from a candidate's model is refused at the end too.

  Outcomes: `ok`, `unknown`, `refused`. Output: `winner` (`letter`, `name`, `model`, `text`),
  `ranking` (each `letter`, `name`, `model`, best first), `why`, `candidates` (each `name`,
  `letter`, `model`, `state`, `text`, `why`, tokens and cost), `left_out`, `judged`, `judge`
  (`model`, `sees_models`), beside `model` (the last that answered: the judge's when it judged),
  `fell_back`, `usage` (every call added up) and `card` (`MishkaAutomation.AI.Step`).
  """

  use MishkaAutomation.StepType,
    key: "ai.compare",
    label: "Compare models",
    summary: "Asks two or three models the same thing, and a judge on another model picks one.",
    kind: :ai,
    effect: :none,
    repeat: :keyed,
    waits: true,
    lane: :call,
    family: "ai",
    outcomes: ["ok", "unknown", "refused"],
    failures: ["unknown", "refused"],
    settings: MishkaAutomation.AI.StepType.Compare.Settings

  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.AI.{Judge, Prompt, Skills, Step}
  alias MishkaAutomation.StepRun
  alias MishkaAutomation.StepType.Helpers

  require Ash.Query

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "LLM, judge, best of, A/B"

  @judge_turn 3
  @woken_turn @judge_turn + 2
  @call_ms 300_000

  defmodule Settings do
    @moduledoc """
    What a Compare models step asks: its `candidates` (two or three, each a `job` or a
    `model_id`), the shared `effort`, `instructions`, `prompt`, `max_tokens` (each candidate's
    answer) and `skills` (as `MishkaAutomation.AI.StepType.CallFields`), the judge's `rubric`,
    whether the judge sees which model wrote what (`judge_sees_models`, off) and the longest
    verdict (`judge_max_tokens`).
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      sub_field :candidates, list(struct()), structs: true, authorized_fields: true do
        field :job, String.t(),
          derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])",
          doc: "The job whose model answers."

        field :model_id, String.t(),
          derives: "validate(optional=[uuid])",
          doc: "One model of the site, which wins over the job."
      end

      field :effort, String.t(),
        derives:
          "sanitize(trim, downcase) validate(optional=[enum=String[low::medium::high::max]])",
        doc: "How hard a model that thinks thinks, over each job's own."

      field :instructions, String.t(),
        default: "",
        derives: "sanitize(trim) validate(string, max_len=20000)",
        doc: "The step's standing words to every candidate, sent first and as written."

      field :prompt, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=100000)",
        doc: "What the step asks, its `{{path}}` placeholders filled from the run."

      field :max_tokens, integer(),
        default: 1024,
        derives: "validate(integer, min_len=1, max_len=64000)",
        doc: "The most tokens each candidate's answer may hold."

      field :skills, list(String.t()),
        default: [],
        derives: "sanitize(uniq) validate(list, max_len=20, each=[string, max_len=120])",
        doc: "The keys of the skills the candidates use."

      field :rubric, String.t(),
        default: "",
        derives: "sanitize(trim) validate(string, max_len=20000)",
        doc: "How the judge judges; empty for its own sentence."

      field :judge_sees_models, boolean(),
        default: false,
        derives: "validate(boolean)",
        doc: "Whether the judge reads which model wrote each answer."

      field :judge_max_tokens, integer(),
        default: 1024,
        derives: "validate(integer, min_len=1, max_len=64000)",
        doc: "The most tokens the judge's verdict may hold."
    end
  end

  defmodule Output do
    @moduledoc "What a Compare models step hands on."
    use GuardedStruct

    guardedstruct do
      field :winner, map(),
        derives: "validate(optional=[map])",
        doc: "The best answer: its `letter`, `name`, `model` and `text`."

      field :ranking, list(map()),
        derives: "validate(optional=[list])",
        doc: "Every answer the judge read, best first: `letter`, `name`, `model`."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why, in the judge's words; or why it could not judge."

      field :candidates, list(map()),
        derives: "validate(optional=[list])",
        doc: "Each candidate: `name`, `letter`, `model`, `state`, `text`, `why`, tokens and cost."

      field :left_out, list(String.t()),
        derives: "validate(optional=[list])",
        doc: "A sentence for each candidate that was refused, failed or did not answer."

      field :judged, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "Whether a judge was asked (one answer left wins without one)."

      field :judge, map(),
        derives: "validate(optional=[map])",
        doc: "The judge's `model` and whether it saw the models (`sees_models`)."

      field :refused, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "True when the step refused to judge."

      field :model, String.t(),
        derives: "validate(optional=[string])",
        doc: "The last model that answered: the judge's when it judged."

      field :fell_back, map(),
        derives: "validate(optional=[map])",
        doc: "nil, or a model it fell back from (`from`) and why (`why`)."

      field :usage, map(),
        derives: "validate(optional=[map])",
        doc: "tokens_in, tokens_out, cache_read, cache_write, reasoning and cost of every call."

      field :card, map(),
        derives: "validate(optional=[map])",
        doc: "The chips, evidence and \"Look at it\" a decision card after it shows."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "A model of the site."
  def need, do: MishkaAutomation.AI.Template.ModelKey.need()

  @impl MishkaAutomation.StepType
  @doc "The winner, the ranking, why, and each candidate with what it cost."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The text of its best answer, inside `winner`: what the steps after it most often read."
  def outputs_of(_settings),
    do: [%{name: "winner.text", kind: "text", doc: gettext("What the best answer says.")}]

  @impl MishkaAutomation.StepType
  @doc "Its Prompt in the Builder."
  def setup_form, do: MishkaAutomation.AI.Builder.PromptSetup

  @impl MishkaAutomation.StepType
  @doc "Its Prompt, Tools, Skills and Checks in the Builder."
  def inspector, do: MishkaAutomationWeb.AI.StepInspector

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do:
      Step.labels()
      |> Map.drop([:job, :model_id])
      |> Map.merge(%{
        candidates: gettext("The models it compares"),
        rubric: gettext("How the judge judges"),
        judge_sees_models: gettext("The judge sees which model wrote what"),
        judge_max_tokens: gettext("Longest verdict (tokens)")
      })

  @impl MishkaAutomation.StepType
  @doc "A new step compares the Writing and Hardest work jobs."
  def seed,
    do: %{
      "candidates" => [%{"job" => "writing"}, %{"job" => "hardest"}],
      "max_tokens" => 1024,
      "judge_max_tokens" => 1024
    }

  @impl MishkaAutomation.StepType
  @doc "Two or three candidates, each naming a job or a model, no two the same, none the judge."
  def check_settings(settings) do
    named = Enum.map(settings.candidates || [], &named/1)

    cond do
      length(named) not in 2..3 ->
        {:error, gettext("Compare two or three models.")}

      nil in named ->
        {:error, gettext("Each model it compares names a job or a model.")}

      named != Enum.uniq(named) ->
        {:error, gettext("Each model it compares is another one.")}

      {:job, Judge.job()} in named ->
        {:error, Judge.own_job()}

      true ->
        :ok
    end
  end

  defp named(%{model_id: id}) when is_binary(id), do: {:model, id}
  defp named(%{job: job}) when is_binary(job), do: {:job, job}
  defp named(_candidate), do: nil

  @impl MishkaAutomation.StepType
  @doc """
  On the workflow's site, when it is published: the judge's model and its fallback are none of
  the candidates' (`MishkaAutomation.AI.Judge.apart/2`). A site with no judge yet is not refused:
  the step then ends as `unknown` until it has one.
  """
  def check_site(settings, site_id) do
    case Judge.apart(site_id, settings.candidates) do
      {:refused, sentence} -> {:error, sentence}
      _may -> :ok
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The prompt as it would be sent to each candidate, and the judge's own words."
  def preview(settings, context) do
    settings
    |> Map.from_struct()
    |> Map.merge(%{model_id: nil, job: nil})
    |> Step.preview(context, Prompt.system(settings, nil))
    |> Map.merge(%{
      "model" => Enum.map(settings.candidates || [], &(&1.model_id || &1.job)),
      "judge" => Judge.job(),
      "judge_system" => Judge.system(settings.rubric)
    })
  end

  @impl MishkaAutomation.StepType
  @doc "A like-real answer: the first candidate wins, so the steps after it read its fields."
  def sample(_settings, _context),
    do: %{
      "winner" => %{
        "letter" => "A",
        "name" => "sample",
        "model" => "sample",
        "text" => gettext("A sample answer: the winning model writes here in a real run.")
      },
      "ranking" => [%{"letter" => "A", "name" => "sample", "model" => "sample"}],
      "why" => gettext("A sample answer: the judge says why here in a real run."),
      "candidates" => [],
      "left_out" => [],
      "judged" => true,
      "model" => "sample",
      "fell_back" => nil,
      "usage" => %{"tokens_in" => 0, "tokens_out" => 0, "cost" => nil}
    }

  @impl MishkaAutomation.StepType
  @doc "Run it for real calls every model and the judge, and spends."
  def sandbox_warnings(_settings, context), do: Step.sandbox_warnings(context)

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with :call <- Step.sandbox(__MODULE__, settings, data, context, "ok") do
      case context[:checkpoint] || saved(context) do
        %{"candidates" => entries} = checkpoint ->
          entries
          |> Enum.filter(&snoozed?/1)
          |> checkpointed(checkpoint, settings, data, context)

        _first ->
          candidates(settings, data, context)
      end
    end
  end

  # With every candidate answered, refused or failed the judge is next; with one asked to slow
  # down, or held by a budget, the step waits first, and on the wake asks only those. A judge
  # stopped at its second ask waits the same way, its first verdict kept.
  defp checkpointed(snoozed, checkpoint, settings, data, context) do
    case {snoozed, checkpoint["judge"], context[:resume]} do
      {[], %{} = judge, nil} -> [judge] |> stopped_by() |> Step.finish(context)
      {[], _judge, _resume} -> judge(checkpoint, settings, data, context)
      {_some, _judge, nil} -> snoozed |> stopped_by() |> Step.finish(context)
      {_some, _judge, _woke} -> again(snoozed, checkpoint, settings, data, context)
    end
  end

  defp snoozed?(%{"state" => "snoozed"}), do: true
  defp snoozed?(_entry), do: false

  # What a stopped call leaves in the checkpoint, and what the step waits for by what several left:
  # room for the first one a budget held, else the longest time a provider asked for.
  defp stopped({:snooze, seconds}), do: %{"seconds" => seconds}

  defp stopped({:held, hold}),
    do: %{
      "held" => %{
        "id" => hold.id,
        "amount" => Decimal.to_string(hold.amount),
        "said" => hold.said
      }
    }

  defp stopped_by(stopped) do
    case Enum.find_value(stopped, & &1["held"]) do
      %{"id" => id, "amount" => amount, "said" => said} ->
        {:held, %{id: id, amount: Decimal.new(amount), said: said}}

      nil ->
        {:snooze, stopped |> Enum.map(& &1["seconds"]) |> Enum.max()}
    end
  end

  # The step's first wait is asked for by its next call, once its step run keeps the checkpoint; a
  # step that woke already hands the checkpoint on with the wait.
  defp waits(why, checkpoint, %{resume: resume} = context) when is_map(resume) do
    with {:ok, %{wait: wait} = asked} <- Step.finish(why, context),
         do: {:ok, %{asked | wait: Map.put(wait, :checkpoint, checkpoint)}}
  end

  defp waits(_why, checkpoint, _context), do: {:ok, %{continue: checkpoint}}

  # A wait starts a new step run, so after a slow-down (a candidate's or the judge's) the answers
  # so far are read from the step run that waited: one query, only on a wake.
  defp saved(%{resume: resume, key: key} = context) when is_map(resume) and is_binary(key) do
    StepRun
    |> Ash.Query.filter(key == ^key and not is_nil(checkpoint))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:checkpoint])
    |> Ash.read_one(tenant: context[:site_id], authorize?: false)
    |> case do
      {:ok, %{checkpoint: checkpoint}} -> checkpoint
      _none -> nil
    end
  end

  defp saved(_context), do: nil

  defp candidates(settings, data, context) do
    case Judge.apart(context[:site_id], settings.candidates) do
      {:ok, names} -> ask(settings, data, context, names)
      {:refused, sentence} -> Step.finish({:refused, sentence}, context)
      {:unknown, sentence} -> unknown(sentence)
    end
  end

  defp unknown(sentence),
    do:
      {:ok,
       %{
         outcome: "unknown",
         output: %{"why" => sentence, "judged" => false},
         log: [%{level: "warn", message: sentence}]
       }}

  defp base(settings, data, context) do
    settings
    |> Map.from_struct()
    |> Map.put(:job, Judge.job())
    |> Step.request(data, context, Prompt.system(settings, nil))
    |> Map.drop([:job, :model_id])
    |> then(&Map.put(&1, :turn, woken(context) * Skills.turns(&1)))
  end

  # A woken piece asks in turns of its own, after every turn the first piece may take, so no two
  # calls share a usage row's key.
  defp woken(%{resume: resume}) when is_map(resume), do: @woken_turn
  defp woken(_context), do: 0

  defp ask(settings, data, context, names) do
    entries =
      settings.candidates
      |> Enum.with_index(&{&1, &2, nil})
      |> called(base(settings, data, context))
      |> Enum.zip(names)
      |> Enum.with_index(&entry/2)

    asked(entries, Judge.order(length(entries), seed(context)), context)
  end

  # After a wait: only the candidates that were stopped are asked again, each at its own place and
  # from the skill reads it had finished, and their answers take the places they held. One that is
  # held waits again; a second slow-down leaves it out.
  defp again(snoozed, %{"candidates" => entries, "order" => order}, settings, data, context) do
    asked_again =
      snoozed
      |> Enum.map(&{Enum.at(settings.candidates, &1["place"]), &1["place"], &1["so_far"]})
      |> called(base(settings, data, context))
      |> Enum.zip(snoozed)
      |> Map.new(fn {result, entry} -> {entry["place"], again_entry(result, entry)} end)

    entries
    |> Enum.map(&Map.get(asked_again, &1["place"], &1))
    |> asked(order, context)
  end

  defp again_entry(result, %{"place" => place, "name" => name} = before) do
    case entry({result, name}, place) do
      %{"seconds" => _again} when is_map_key(before, "seconds") ->
        %{
          "place" => place,
          "name" => name,
          "state" => "failed",
          "why" => gettext("Its provider asked to slow down again after the step waited.")
        }

      entry ->
        entry
    end
  end

  defp called(candidates, base),
    do:
      candidates
      |> Task.async_stream(&call(&1, base),
        max_concurrency: 3,
        ordered: true,
        timeout: @call_ms,
        on_timeout: :kill_task
      )
      |> Enum.to_list()

  defp call({candidate, place, so_far}, base) do
    base
    |> Map.merge(model(candidate))
    |> Map.put(:turn, base.turn + place * Skills.turns(base))
    |> Step.text(so_far)
  end

  defp model(%{model_id: id}) when is_binary(id), do: %{model_id: id}
  defp model(%{job: job}), do: %{job: job}

  defp entry({{:ok, {:ok, %Answer{} = answer}}, name}, place),
    do: %{
      "place" => place,
      "name" => name,
      "state" => "answered",
      "answer" => kept(answer)
    }

  defp entry({{:ok, {:refused, sentence}}, name}, place),
    do: %{"place" => place, "name" => name, "state" => "refused", "why" => sentence}

  defp entry({{:ok, {why, asked}}, name}, place) when why in [:snooze, :held],
    do:
      Map.merge(
        %{"place" => place, "name" => name, "state" => "snoozed"},
        stopped({why, asked})
      )

  defp entry({{:ok, {why, asked, so_far}}, name}, place) when why in [:snooze, :held],
    do: {{:ok, {why, asked}}, name} |> entry(place) |> Map.put("so_far", so_far)

  defp entry({{:ok, {:error, %{message: sentence} = error}}, name}, place),
    do:
      {{:ok, {:error, sentence}}, name}
      |> entry(place)
      |> Map.merge(%{
        "final" => to_string(error[:why] || :stopped),
        "call_stopped_by" => error[:call_stopped_by]
      })

  defp entry({{:ok, {:error, sentence}}, name}, place),
    do: %{"place" => place, "name" => name, "state" => "failed", "why" => sentence}

  defp entry({{:exit, _reason}, name}, place),
    do: %{
      "place" => place,
      "name" => name,
      "state" => "failed",
      "why" => gettext("It did not answer in time.")
    }

  defp kept(%Answer{usage: usage, fell_back: fell_back} = answer),
    do: %{
      "text" => answer.text,
      "model" => answer.model,
      "provider" => answer.provider,
      "at" => answer.at && DateTime.to_iso8601(answer.at),
      "usage" => Map.new(usage, fn {key, value} -> {to_string(key), plain(value)} end),
      "fell_back" =>
        fell_back && Map.new(fell_back, fn {key, value} -> {to_string(key), plain(value)} end)
    }

  defp plain(value) when is_atom(value) and not is_nil(value) and not is_boolean(value),
    do: Atom.to_string(value)

  defp plain(value), do: value

  # A candidate asked to slow down, or held by a budget, is not one that failed: while one waits,
  # the answers so far are the checkpoint, the step waits, and the wake asks only the ones that
  # waited.
  defp asked(entries, order, context) do
    answered = Enum.filter(entries, &(&1["state"] == "answered"))
    snoozed = Enum.filter(entries, &snoozed?/1)
    checkpoint = %{"candidates" => entries, "order" => order}

    case {answered, Enum.any?(entries, &held?/1), snoozed} do
      {[], true, _snoozed} -> none(entries, context)
      {_answered, _held, [_one | _more]} -> snoozed |> stopped_by() |> waits(checkpoint, context)
      {[], _held, []} -> none(entries, context)
      {[_one], _held, []} -> alone(entries)
      _two_or_more -> {:ok, %{continue: checkpoint}}
    end
  end

  defp seed(context),
    do: context[:step_run_id] || "#{context[:run_id]}:#{context[:step_id]}:#{context[:visit]}"

  defp none(entries, context) do
    said = Enum.map_join(entries, " ", &left_out/1)

    cond do
      Enum.any?(entries, &held?/1) ->
        %{"why" => why} = held = Enum.find(entries, &held?/1)
        {:error, error} = final(why, :stopped)
        Step.finish({:error, Map.put(error, :call_stopped_by, held["call_stopped_by"])}, context)

      Enum.all?(entries, &(&1["state"] == "refused")) ->
        Step.finish({:refused, said}, context)

      true ->
        none = gettext("No model answered:") <> " " <> said

        case Enum.any?(entries, & &1["final"]) do
          true -> none |> final(:turned_down) |> Step.finish(context)
          false -> Step.finish({:error, none}, context)
        end
    end
  end

  # The step ends with it and is not tried again: `t:MishkaAutomation.AI.Call.final/0`.
  defp final(sentence, why),
    do: {:error, %{message: sentence, retryable: false, why: why}}

  # A candidate that was stopped before it was asked, by a budget say, says so itself.
  defp held?(entry), do: entry["final"] == "stopped"

  defp left_out(%{"state" => "refused", "name" => name, "why" => why}),
    do: gettext("{$name} refused: {$why}", name: name, why: why)

  defp left_out(%{"name" => name, "why" => why}),
    do: gettext("{$name} failed: {$why}", name: name, why: why)

  defp alone(entries) do
    [only] = Enum.filter(entries, &(&1["state"] == "answered"))
    shown = Map.put(only, "letter", "A")
    winner = winner(shown)

    why =
      gettext("Only {$name} answered, so there was nothing to compare.", name: only["name"])

    output = %{
      "winner" => winner,
      "ranking" => [Map.delete(winner, "text")],
      "why" => why,
      "judged" => false,
      "judge" => nil
    }

    done("ok", output, entries, [shown], [])
  end

  defp judge(%{"candidates" => entries, "order" => order} = checkpoint, settings, data, context) do
    shown =
      order
      |> Enum.map(&Enum.at(entries, &1))
      |> Enum.filter(&(&1["state"] == "answered"))
      |> Enum.zip_with(Judge.letters(3), &Map.put(&1, "letter", &2))

    letters = Enum.map(shown, & &1["letter"])

    base = base(settings, data, context)

    request =
      base
      |> Skills.drop()
      |> Map.merge(%{
        job: Judge.job(),
        effort: nil,
        system: Judge.system(settings.rubric),
        messages:
          Judge.messages(
            Helpers.written(settings.prompt, data),
            Enum.map(shown, &shown_to_judge/1),
            settings.judge_sees_models
          ),
        schema: Judge.schema(letters),
        max_tokens: settings.judge_max_tokens,
        turn: base.turn + @judge_turn * Skills.turns(base)
      })

    checkpoint["judge"]
    |> first_verdict(request)
    |> verdict(
      request,
      settings,
      {entries, shown, letters},
      [],
      Map.put(context, :checkpoint, checkpoint)
    )
  end

  # The first verdict a slowed-down second ask kept is read again as it was answered: it does not
  # fit again, and only the second ask is made.
  defp first_verdict(%{"answer" => answer, "object" => object}, _request) do
    [first] = answer_of(%{"state" => "answered", "answer" => answer})
    {:ok, %{first | object: object}}
  end

  defp first_verdict(_none, request), do: Step.object(request)

  defp shown_to_judge(entry),
    do: %{
      "letter" => entry["letter"],
      "text" => entry["answer"]["text"],
      "model" => entry["answer"]["model"]
    }

  defp verdict(
         {:ok, answer},
         request,
         settings,
         {entries, shown, letters} = asked,
         before,
         context
       ) do
    judged = before ++ [answer]
    object = Step.object_of(answer)

    case {own_model?(answer, shown), Judge.checked(object, letters), before} do
      {true, _checked, _before} ->
        sentence =
          gettext(
            "The judge answered with {$model}, a model it compares. A model that grades its own work passes too much.",
            model: answer.model
          )

        refused(sentence, entries, shown, judged, settings)

      {false, {:ok, picked}, _before} ->
        picked(picked, entries, shown, judged, settings)

      {false, {:error, sentences}, []} ->
        said = Enum.join([gettext("Your verdict did not fit, answer again:") | sentences], " ")

        request
        |> Step.again(object, said)
        |> Step.object()
        |> verdict(request, settings, asked, judged, context)

      {false, {:error, sentences}, _again} ->
        sentence =
          gettext("The judge's verdict did not fit twice: {$errors}.",
            errors: Enum.join(sentences, "; ")
          )

        undecided(sentence, entries, shown, judged, settings)
    end
  end

  defp verdict(
         {:refused, sentence},
         _request,
         settings,
         {entries, shown, _letters},
         before,
         _context
       ),
       do:
         undecided(
           gettext("The judge refused: {$why}", why: sentence),
           entries,
           shown,
           before,
           settings
         )

  defp verdict(
         {:snooze, seconds},
         _request,
         settings,
         {entries, shown, _letters},
         before,
         %{resume: resume} = _context
       )
       when is_map(resume) and not is_map_key(resume, "budget") do
    sentence =
      gettext(
        "The judge's provider asked to wait {$seconds} seconds, and the step has already waited once.",
        seconds: seconds
      )

    undecided(sentence, entries, shown, before, settings)
  end

  defp verdict({why, _asked_to} = stopped, _request, _settings, _asked, before, context)
       when why in [:snooze, :held],
       do: judge_waits(stopped, before, context)

  defp verdict(
         {:error, %{why: :stopped}} = stopped,
         _request,
         _settings,
         _asked,
         _before,
         context
       ),
       do: Step.finish(stopped, context)

  defp verdict(
         {:error, error},
         _request,
         settings,
         {entries, shown, _letters},
         before,
         _context
       ) do
    undecided(
      gettext("The judge failed: {$why}", why: said_by(error)),
      entries,
      shown,
      before,
      settings
    )
  end

  defp said_by(%{message: sentence}), do: sentence
  defp said_by(sentence), do: sentence

  # The candidates are in the checkpoint already; the judge's first verdict, when it did not fit,
  # goes there too.
  defp judge_waits(why, [], %{resume: resume, checkpoint: checkpoint} = context)
       when is_map(resume),
       do: waits(why, checkpoint, context)

  defp judge_waits(why, [], context), do: Step.finish(why, context)

  defp judge_waits(why, [first], %{checkpoint: checkpoint} = context) do
    judge =
      Map.merge(stopped(why), %{"answer" => kept(first), "object" => Step.object_of(first)})

    waits(why, Map.put(checkpoint, "judge", judge), context)
  end

  defp own_model?(%Answer{model: model}, shown),
    do: Enum.any?(shown, &(&1["answer"]["model"] == model))

  defp picked(
         %{"winner" => letter, "ranking" => ranking, "why" => why},
         entries,
         shown,
         judged,
         settings
       ) do
    by_letter = Map.new(shown, &{&1["letter"], &1})

    output = %{
      "winner" => winner(by_letter[letter]),
      "ranking" => Enum.map(ranking, &(by_letter[&1] |> winner() |> Map.delete("text"))),
      "why" => why,
      "judged" => true,
      "judge" => judge_of(judged, settings)
    }

    done("ok", output, entries, shown, judged)
  end

  defp undecided(sentence, entries, shown, judged, settings) do
    output = %{"why" => sentence, "judged" => false, "judge" => judge_of(judged, settings)}
    done("unknown", output, entries, shown, judged, [%{level: "warn", message: sentence}])
  end

  defp refused(sentence, entries, shown, judged, settings) do
    output = %{
      "why" => sentence,
      "refused" => true,
      "judged" => false,
      "judge" => judge_of(judged, settings)
    }

    done("refused", output, entries, shown, judged, [%{level: "warn", message: sentence}])
  end

  defp judge_of([], _settings), do: nil

  defp judge_of(judged, settings),
    do: %{"model" => List.last(judged).model, "sees_models" => settings.judge_sees_models}

  defp winner(%{"letter" => letter, "name" => name, "answer" => answer}),
    do: %{
      "letter" => letter,
      "name" => name,
      "model" => answer["model"],
      "text" => answer["text"]
    }

  defp done(outcome, output, entries, shown, judged, lines \\ []) do
    letters = Map.new(shown, &{&1["place"], &1["letter"]})
    answers = Enum.flat_map(entries, &answer_of/1) ++ judged

    output =
      Map.merge(output, %{
        "candidates" => Enum.map(entries, &candidate(&1, letters[&1["place"]])),
        "left_out" =>
          for(%{"state" => state} = entry <- entries, state != "answered", do: left_out(entry))
      })

    {:done, outcome, output, answers, answer_card(answers, output)}
    |> Step.finish(%{})
    |> logged(lines)
  end

  defp logged({:ok, done}, []), do: {:ok, done}
  defp logged({:ok, done}, lines), do: {:ok, Map.update(done, :log, lines, &(&1 ++ lines))}

  defp candidate(%{"answer" => answer} = entry, letter) do
    usage = answer["usage"]

    %{
      "name" => entry["name"],
      "letter" => letter,
      "model" => answer["model"],
      "state" => "answered",
      "text" => answer["text"],
      "why" => nil,
      "tokens_in" => usage["tokens_in"],
      "tokens_out" => usage["tokens_out"],
      "cost" => usage["cost"]
    }
  end

  defp candidate(entry, _letter),
    do: %{
      "name" => entry["name"],
      "letter" => nil,
      "model" => nil,
      "state" => entry["state"],
      "text" => nil,
      "why" => entry["why"],
      "tokens_in" => 0,
      "tokens_out" => 0,
      "cost" => nil
    }

  defp answer_of(%{"state" => "answered", "answer" => answer}) do
    usage = answer["usage"]

    [
      %Answer{
        text: answer["text"],
        model: answer["model"],
        provider: answer["provider"],
        fell_back: fell_back(answer["fell_back"]),
        at: answered_at(answer["at"]),
        usage: %{
          tokens_in: usage["tokens_in"] || 0,
          tokens_out: usage["tokens_out"] || 0,
          cache_read: usage["cache_read"] || 0,
          cache_write: usage["cache_write"] || 0,
          reasoning: usage["reasoning"] || 0,
          cost: usage["cost"],
          cost_from: cost_from(usage["cost_from"])
        }
      }
    ]
  end

  defp answer_of(_entry), do: []

  defp answered_at("" <> text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _not_a_time -> nil
    end
  end

  defp answered_at(_none), do: nil

  defp cost_from("none"), do: :none
  defp cost_from("partial"), do: :partial
  defp cost_from(_priced), do: :price_list

  defp fell_back(%{"from" => from} = fell_back),
    do: %{from: from, why: fell_back["why"], said: fell_back["said"]}

  defp fell_back(_none), do: nil

  defp answer_card(answers, %{"winner" => %{} = winner} = output) do
    Step.card(
      answers,
      [winner["name"]],
      [
        %{"text" => gettext("Winner"), "value" => Step.short(winner["model"]), "tone" => "ok"},
        %{"text" => gettext("Why"), "value" => Step.short(output["why"]), "tone" => "ok"}
      ],
      %{"label" => gettext("The winning answer"), "text" => Step.short(winner["text"], 20_000)}
    )
  end

  defp answer_card(answers, output),
    do:
      Step.card(
        answers,
        [],
        [%{"text" => gettext("Judged"), "value" => Step.short(output["why"]), "tone" => "warn"}],
        nil
      )
end
