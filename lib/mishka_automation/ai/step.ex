# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Step do
  @moduledoc """
  What the one-call AI steps share (`ai.generate`, `ai.extract`, `ai.classify`, #259): the
  request a step sends through `MishkaAutomation.AI.Call`, what its answer becomes for the engine,
  and the sandbox's written-down answer.

    * `request/5` names the step's run, step, step run, workflow, project, visit, person and
      `max_tokens`, so the budget gate matches the call's budgets and worst case and its usage
      row ties to them (`MishkaAutomation.Spend.record/1`, key
      `run:step:visit:attempt:turn:call`) and its session id is `run_id:step_id`. The project is read
      from the workflow (one query): the context carries the workflow, not its project.
    * `finish/2` turns a call's answer into the step's:
      * an answer: the step's outcome and output, with `model`, `fell_back` (nil, or
        `%{"from" =>, "why" =>, "said" =>}`), `usage` (the tokens and the cost of every call the
        step made) and `card` (the chips, evidence and "Look at it" a decision card after it
        shows, `MishkaAutomation.Decisions.Card`); a `model_call` line per call: the model, the
        tokens, the cost, the cache read and whether it fell back (the budget gate's
        cheaper-model sentence when it moved the call);
      * a refusal: the outcome `refused`, its sentence in the output and a `warn` line;
      * a snooze (`{:snooze, seconds}`, the provider asked to slow down): the engine's timer
        wait until then, a Wait row the run keeps (`{:ok, %{wait: %{until: at}}}`), never a
        sleep; a step that snoozes again when it wakes fails that try, so its retry policy
        decides what follows. A snooze on a later call (`{:snooze, seconds, answers}`, from
        `keeping/2`) keeps the answers the provider already billed in the piece's saved Durable
        answer (`kept`), and the woken piece goes on from that call (`first/3`): an answer that
        cost money is never asked for again;
      * a call the budget gate held (`{:error, "Held: …"}`): the step's failure at once, with
        no retry (`retryable: false`);
      * anything else: the step's failure, tried again by its policy.
    * `sandbox/5`: in a sandbox run the step answers its sample with what it would have sent,
      unless its author picked "Run it for real" (`MishkaAutomation.Engine.Sandbox`): an AI step
      has no effect, but it spends.

  A step type that repeats (`repeat: :keyed`) runs as a Durable piece, so a job that crashes
  after the call and before the engine settles the step reads the step's saved answer and never
  calls the model a second time (`MishkaAutomation.Engine.Piece`). The same saved answer carries
  a step's billed answers over a slow-down's wait: the woken piece is a Durable execution of its
  own (`:resume` after the id of the one that waited), which reads the answers the one before
  it kept (`first/3`) and asks only the call that was asked to wait.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Jido.Durable
  alias MishkaAutomation.AI.{Call, Prompt, Skills}
  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.Engine
  alias MishkaAutomation.StepType.Helpers

  @efforts %{"low" => :low, "medium" => :medium, "high" => :high, "max" => :max}
  @recorded [:mishka_cms, :automation_sandbox, :recorded]
  @usage %{
    "tokens_in" => 0,
    "tokens_out" => 0,
    "cache_read" => 0,
    "cache_write" => 0,
    "reasoning" => 0,
    "cost" => nil
  }

  @typedoc "What a step has once its model answered: its outcome, its output, the answers, its card."
  @type done :: {:done, String.t(), map(), [Answer.t()], map()}

  @typedoc "A slow-down on a later call of the step, with the answers before it (`keeping/2`)."
  @type snoozed :: {:snooze, pos_integer(), [Answer.t()]}

  @doc """
  The call `MishkaAutomation.AI.Call` is asked for a step with `settings`, the run's `data`, the
  engine's `context` and the stable `system` prompt (`MishkaAutomation.AI.Prompt.system/2`);
  `extra` adds to it (a `schema`, a `turn`, more `messages`). The step's skills end the system
  prompt (`MishkaAutomation.AI.Skills.put/2`).
  """
  @spec request(struct(), map(), map(), String.t(), keyword()) :: map()
  def request(settings, data, context, system, extra \\ []) do
    workflow_id = workflow_id(context[:origin])
    started_by = started_by(context[:started_by_kind])

    settings
    |> model()
    |> Map.merge(%{
      site_id: context[:site_id],
      system: system,
      messages: Prompt.messages(settings, data),
      max_tokens: settings.max_tokens,
      effort: Map.get(@efforts, settings.effort),
      run_id: context[:run_id],
      step_id: context[:step_id],
      step_run_id: context[:step_run_id],
      workflow_id: workflow_id,
      project_id: project_id(context[:site_id], workflow_id),
      scope: context[:scope],
      visit: context[:visit] || 1,
      attempt: context[:attempt] || 1,
      actor_id: actor_id(context[:actor]),
      started_by_kind: started_by,
      attended?: started_by == :person
    })
    |> Map.merge(Map.new(extra))
    |> Skills.put(settings.skills)
  end

  defp model(%{model_id: id}) when is_binary(id), do: %{model_id: id}
  defp model(%{job: job}), do: %{job: job}

  defp workflow_id(%{workflow_id: id}), do: id
  defp workflow_id(%{"workflow_id" => id}), do: id
  defp workflow_id(_origin), do: nil

  defp started_by(kind) when is_atom(kind) and not is_nil(kind), do: kind
  defp started_by(_kind), do: :person

  defp actor_id(%{id: id}), do: id
  defp actor_id(_actor), do: nil

  defp project_id(site_id, workflow_id) when is_binary(site_id) and is_binary(workflow_id) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:project_id])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{project_id: project_id}} -> project_id
      _none -> nil
    end
  end

  defp project_id(_site_id, _workflow_id), do: nil

  @doc """
  In a sandbox run that did not pick "Run it for real", the step's written-down answer: the
  `outcome` given, its `c:MishkaAutomation.StepType.sample/2` with `"recorded"`, `"would"` (its
  `c:MishkaAutomation.StepType.preview/2`) and `"sample"`, as the sandbox writes down a step with
  an effect. `:call` otherwise: the step calls its model.
  """
  @spec sandbox(module(), struct(), map(), map(), String.t()) :: :call | {:ok, map()}
  def sandbox(module, settings, data, %{sandbox: true} = context, outcome) do
    case context[:stand_in] do
      %{"mode" => "run"} ->
        :call

      _write_down ->
        given = Map.put(context, :data, data)

        :telemetry.execute(@recorded, %{}, %{
          run_id: context[:run_id],
          step_id: context[:step_id],
          type: MishkaAutomation.Plugins.key(module),
          why: :spends
        })

        output =
          settings
          |> module.sample(given)
          |> Map.merge(%{
            "recorded" => true,
            "would" => module.preview(settings, given),
            "sample" => true
          })

        {:ok, %{outcome: outcome, output: output, recorded: true}}
    end
  end

  def sandbox(_module, _settings, _data, _context, _outcome), do: :call

  @doc "The words of the Setup fields every AI step shares (`MishkaAutomation.AI.StepType.CallFields`)."
  @spec labels() :: %{atom() => String.t()}
  def labels,
    do: %{
      job: gettext("Whose model answers"),
      model_id: gettext("Or this model"),
      effort: gettext("How hard it thinks"),
      instructions: gettext("Instructions"),
      prompt: gettext("What it asks"),
      max_tokens: gettext("Longest answer (tokens)"),
      skills: gettext("Skills")
    }

  @doc "What its author reads before a sandbox try: a run for real calls the model and spends."
  @spec sandbox_warnings(map()) :: [String.t()]
  def sandbox_warnings(%{sandbox: "run"}),
    do: [gettext("Run it for real calls the model and counts against the site's budgets.")]

  def sandbox_warnings(_context), do: []

  @doc """
  What a step's sandbox preview shows: the model it names, the system prompt and the prompt as
  they would be sent, and its output cap. No key is in any of them.
  """
  @spec preview(struct(), map(), String.t()) :: map()
  def preview(settings, context, system) do
    %{
      "model" => settings.model_id || settings.job,
      "effort" => settings.effort,
      "system" => system,
      "prompt" => Helpers.written(settings.prompt, context[:data] || %{}),
      "skills" => settings.skills,
      "max_tokens" => settings.max_tokens
    }
  end

  @doc """
  Asks for text: `MishkaAutomation.AI.Call.text/2`, reading the skills' files the model asks for
  (`MishkaAutomation.AI.Skills.ask/2`).
  """
  @spec text(map()) :: Call.result() | {:error, map()}
  def text(request), do: Skills.ask(request, &Call.text/1)

  @doc """
  `text/1` for a step that keeps the skill reads a slow-down stopped, going on from `so_far`
  (`MishkaAutomation.AI.Skills.ask/3`): a slow-down after a read is `{:snooze, seconds, so_far}`.
  """
  @spec text(map(), Skills.so_far() | nil) ::
          Call.result() | {:snooze, pos_integer(), Skills.so_far()} | {:error, map()}
  def text(request, so_far), do: Skills.ask(request, &Call.text/1, so_far)

  @doc """
  Asks for typed output: `MishkaAutomation.AI.Call.object/2`, reading the skills' files the
  model asks for (`MishkaAutomation.AI.Skills.ask/2`).
  """
  @spec object(map()) :: Call.result() | {:error, map()}
  def object(request), do: Skills.ask(request, &Call.object/1)

  @doc "The typed answer of `answer` as plain data with string keys (`%{}` when it holds none)."
  @spec object_of(Answer.t()) :: map()
  def object_of(%Answer{object: object}), do: MishkaAutomation.Shapes.to_data(object || %{})

  @doc """
  The step's first answer: the one the piece that waited on a slow-down kept (`finish/2`), when
  this piece woke from that wait, else what `ask` answers for `request`. A woken piece reads its
  step run's execution id and the saved Durable answer of the piece before it (two reads, only
  after a wait); every other piece reads nothing.
  """
  @spec first(map(), map(), (map() -> Call.result())) :: Call.result()
  def first(request, context, ask) do
    case kept(context) do
      [answer | _later] -> {:ok, answer}
      [] -> ask.(request)
    end
  end

  defp kept(%{resume: resume, step_run_id: id, site_id: site_id})
       when is_map(resume) and is_binary(id) do
    with {:ok, %{execution_id: woken}} <- execution(id, site_id),
         {:ok, ref} <- Durable.ref(Engine.instance(), String.replace_suffix(woken, ":resume", "")),
         {:ok, %{kept: [%Answer{} | _later] = answers}} <- Durable.result(Engine.instance(), ref) do
      answers
    else
      _none -> []
    end
  end

  defp kept(_context), do: []

  defp execution(step_run_id, site_id) do
    MishkaAutomation.StepRun
    |> Ash.Query.filter(id == ^step_run_id)
    |> Ash.Query.select([:execution_id])
    |> Ash.read_one(tenant: site_id, authorize?: false)
  end

  @doc """
  What a later call of the step answered (`result`), with the `answers` before it kept when the
  provider asked to slow down (`{:snooze, seconds, answers}`), so `finish/2` saves them for the
  woken piece; any other result as it is.
  """
  @spec keeping(Call.result(), [Answer.t()]) :: Call.result() | snoozed()
  def keeping({:snooze, seconds}, answers), do: {:snooze, seconds, answers}
  def keeping(result, _answers), do: result

  @doc """
  The same request asked once more, as its next turn: the model's answer and `said` (what was
  wrong with it) added to its messages, so it can answer again. Its turn comes after the ones
  the first ask may have taken to read the skills' files (`MishkaAutomation.AI.Skills.turns/1`),
  so no two calls of the step share a usage row's key.
  """
  @spec again(map(), map(), String.t()) :: map()
  def again(request, answered, said) do
    request
    |> Map.put(:turn, Map.get(request, :turn, 0) + Skills.turns(request))
    |> Map.update!(
      :messages,
      &(&1 ++
          [
            %{role: "assistant", content: JSON.encode!(answered)},
            %{role: "user", content: said}
          ])
    )
  end

  @doc "The step's answer for the engine, from what its model said (see the moduledoc)."
  @spec finish(done() | snoozed() | Call.result(), map()) :: {:ok, map()} | {:error, term()}
  def finish({:done, outcome, output, answers, card}, _context) do
    done = %{
      outcome: outcome,
      output: Map.merge(output, meta(answers, card)),
      log: Enum.map(answers, &line/1)
    }

    {:ok, done}
  end

  def finish({:refused, sentence}, _context),
    do:
      {:ok,
       %{
         outcome: "refused",
         output: %{"refused" => true, "why" => sentence},
         log: [%{level: "warn", message: sentence}]
       }}

  def finish({:snooze, seconds}, context), do: finish({:snooze, seconds, []}, context)

  def finish({:snooze, seconds, _answers}, %{resume: resume} = _context) when is_map(resume),
    do:
      {:error,
       gettext(
         "The model's provider asked to wait {$seconds} seconds again: this try ends and the step's retry decides.",
         seconds: seconds
       )}

  def finish({:snooze, seconds, answers}, context) do
    until = DateTime.add(context[:now] || DateTime.utc_now(), seconds, :second)
    {:ok, %{wait: %{until: until}, kept: answers}}
  end

  def finish({:error, "Held: " <> _rest = sentence}, _context),
    do: {:error, %{message: sentence, retryable: false}}

  def finish({:error, sentence}, _context), do: {:error, sentence}

  defp meta(answers, card) do
    %{
      "model" => List.last(answers).model,
      "fell_back" => Enum.find_value(answers, &fell_back(&1.fell_back)),
      "usage" => Enum.reduce(answers, @usage, &summed/2),
      "card" => card
    }
  end

  defp fell_back(%{from: from, why: why} = fell_back),
    do: %{"from" => from, "why" => to_string(why), "said" => fell_back[:said]}

  defp fell_back(_none), do: nil

  defp summed(%{usage: usage}, sum) do
    %{
      "tokens_in" => sum["tokens_in"] + usage.tokens_in,
      "tokens_out" => sum["tokens_out"] + usage.tokens_out,
      "cache_read" => sum["cache_read"] + usage.cache_read,
      "cache_write" => sum["cache_write"] + usage.cache_write,
      "reasoning" => sum["reasoning"] + usage.reasoning,
      "cost" => cost(sum["cost"], usage.cost)
    }
  end

  defp cost(nil, cost), do: cost
  defp cost(sum, nil), do: sum
  defp cost(sum, cost), do: sum + cost

  defp line(%Answer{usage: usage, model: model} = answer) do
    said =
      gettext(
        "{$model} answered: {$in} tokens in, {$out} out, {$read} read from the cache, {$cost}.",
        model: model,
        in: usage.tokens_in,
        out: usage.tokens_out,
        read: usage.cache_read,
        cost: dollars(usage.cost)
      )

    %{
      kind: "model_call",
      level: "info",
      message: said <> fell_back_said(answer.fell_back),
      meta: %{
        "model" => model,
        "tokens_in" => usage.tokens_in,
        "tokens_out" => usage.tokens_out,
        "cache_read" => usage.cache_read,
        "cost" => usage.cost,
        "fell_back" => answer.fell_back && to_string(answer.fell_back.from)
      }
    }
  end

  defp fell_back_said(%{said: said}) when is_binary(said) and said != "", do: " " <> said

  defp fell_back_said(%{from: from}),
    do: " " <> gettext("It fell back from {$from}.", from: from)

  defp fell_back_said(_none), do: ""

  @doc "A cost in US dollars as a person reads it: `$0.000123`, or \"no price\"."
  @spec dollars(number() | nil) :: String.t()
  def dollars(nil), do: gettext("no price")
  def dollars(cost), do: "$" <> :erlang.float_to_binary(cost / 1, decimals: 6)

  @doc """
  The card a decision after the step shows (`MishkaAutomation.Decisions.Card`): the step's own
  `chips` first, then the model; as evidence, `proof` first, then the model, the cost and a
  fallback; and its "Look at it" (`look`, or nil).
  """
  @spec card([Answer.t()], [String.t()], [map()], map() | nil) :: map()
  def card(answers, chips, proof, look) do
    last = List.last(answers)
    cost = Enum.reduce(answers, nil, &cost(&2, &1.usage.cost))
    from = Enum.find_value(answers, &fell_back(&1.fell_back))

    %{
      "chips" => (chips ++ [last.model]) |> Enum.map(&String.slice(&1, 0, 60)) |> Enum.take(8),
      "proof" =>
        proof ++
          [
            %{"text" => gettext("Model"), "value" => short(last.model), "tone" => "ok"},
            %{"text" => gettext("Cost"), "value" => dollars(cost), "tone" => "ok"}
          ] ++ fell_back_proof(from),
      "look" => look
    }
  end

  defp fell_back_proof(nil), do: []

  defp fell_back_proof(%{"from" => from}),
    do: [%{"text" => gettext("Fell back from"), "value" => short(from), "tone" => "warn"}]

  @doc "A text cut to `most` characters, for a card's value."
  @spec short(String.t() | nil, pos_integer()) :: String.t() | nil
  def short(text, most \\ 80)
  def short(nil, _most), do: nil
  def short(text, most), do: String.slice(text, 0, most)
end
