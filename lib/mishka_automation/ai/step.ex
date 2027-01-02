# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Step do
  @moduledoc """
  What the one-call AI steps share (`ai.generate`, `ai.extract`, `ai.classify`, `ai.answer`): the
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
        step made), `files_read` when its model asked for a file of its skills, and `card` (the chips, evidence and "Look at it" a decision card after it
        shows, `MishkaAutomation.Decisions.Card`); a `model_call` line per call: the model, the
        tokens, the cost, the cache read and whether it fell back (the budget gate's
        cheaper-model sentence when it moved the call);
      * a refusal: the outcome `refused`, its sentence in the output and a `warn` line;
      * a snooze (`{:snooze, seconds}`, the provider asked to slow down): the engine's timer
        wait until then, a Wait row the run keeps (`{:ok, %{wait: %{until: at}}}`), never a
        sleep; a step that snoozes again when it wakes fails that try, so its retry policy
        decides what follows. A snooze from `ask/4` (`{:snooze, seconds, kept}`) keeps the
        answers and the skill reads the provider already billed in the piece's saved Durable
        answer (`kept`), and the woken piece goes on from there: a turn that cost money is never
        asked for again;
      * a call a budget held (`{:held, hold}`, `t:MishkaAutomation.AI.Call.hold/0`, #287): the step
        waits for room (`{:ok, %{wait: %{budget: hold}}}`,
        `MishkaAutomation.Resources.Fragments.WaitBudget`) with the same things kept as over a
        slow-down, and waits again when it is held again. In a sandbox run, which a person is
        watching (`MishkaAutomation.ask/1` runs one too), it fails at once with the hold's sentence;
      * a wait for a person's own agent, when the step gives it the work (`{:outside, wait}`,
        `MishkaAutomation.AI.OwnAgent`);
      * a call refused before it was sent ("Held: …", such as a provider whose cap stops its steps,
        or "Stopped: …", such as what one run may spend): the step's failure at once, with no retry
        (`t:MishkaAutomation.AI.Call.final/0`);
      * a request the provider turned down (`MishkaAutomation.AI.Said.turned_down?/1`, a 400 say):
        the same, since the same request is turned down again;
      * anything else: the step's failure, tried again by its policy.
    * `sandbox/5`: in a sandbox run the step answers its sample with what it would have sent,
      unless its author picked "Run it for real" (`MishkaAutomation.Engine.Sandbox`): an AI step
      has no effect, but it spends.

  A step type that repeats (`repeat: :keyed`) runs as a Durable piece, so a job that crashes
  after the call and before the engine settles the step reads the step's saved answer and never
  calls the model a second time (`MishkaAutomation.Engine.Piece`). The same saved answer carries
  a step's billed answers over a slow-down's wait: the woken piece is a Durable execution of its
  own (`MishkaAutomation.Engine.Piece.before/1`), which reads what the one before it kept
  (`kept/1`) and asks only the turn that was asked to wait. Its calls keep usage rows of their own
  too: a turn whose first model refused before its fallback was held asks both again.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Jido.Durable
  alias MishkaAutomation.AI.{Call, OwnAgent, Picture, Prompt, Skills}
  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.Engine
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Events
  alias MishkaAutomation.Guard.Reader
  alias MishkaAutomation.Hooks.AddNotesAndLessons
  alias MishkaAutomation.Settings.Pipeline
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomation.StepType.Helpers

  @efforts %{"low" => :low, "medium" => :medium, "high" => :high, "max" => :max}
  @nothing %{answers: [], so_far: nil}
  @free %{
    tokens_in: 0,
    tokens_out: 0,
    cache_read: 0,
    cache_write: 0,
    reasoning: 0,
    cost: 0.0,
    cost_from: :provider
  }
  @recorded [:mishka_cms, :automation_sandbox, :recorded]
  @usage %{
    "tokens_in" => 0,
    "tokens_out" => 0,
    "cache_read" => 0,
    "cache_write" => 0,
    "reasoning" => 0,
    "cost" => nil,
    "unpriced_calls" => 0
  }

  # What `finish/2` puts beside a step's own values.
  @meta ~w(model fell_back usage card files_read)

  @typedoc "What a step has once its model answered: its outcome, its output, the answers, its card."
  @type done :: {:done, String.t(), map(), [Answer.t()], map()}

  @typedoc "What a slowed-down call leaves: the answers before it and its finished skill reads."
  @type kept :: %{answers: [Answer.t()], so_far: Skills.so_far() | nil}

  @typedoc "A slow-down, or a hold, on a call of the step, with what the woken piece goes on from (`ask/4`)."
  @type snoozed :: {:snooze, pos_integer(), kept()} | {:held, Call.hold(), kept()}

  @doc """
  What a `guarded_struct` builder made of a model's answer, its errors said as the lines the model
  is asked again with.
  """
  @spec built({:ok, struct()} | {:error, term()}) :: {:ok, struct()} | {:error, [String.t()]}
  def built({:ok, answer}), do: {:ok, answer}

  def built({:error, errors}),
    do: {:error, Enum.map(List.wrap(errors), &"#{Map.get(&1, :field)}: #{Map.get(&1, :message)}")}

  @doc """
  The call `MishkaAutomation.AI.Call` is asked for a step with `settings`, the run's `data`, the
  engine's `context` and the stable `system` prompt (`MishkaAutomation.AI.Prompt.system/2`);
  `extra` adds to it (a `schema`, a `turn`), and its `messages` take the place of the step's `prompt`
  for a step that has none. A trial of an eval suite is asked for the site and its project, never
  against its workflow's own budget. The step's skills end the system prompt
  (`MishkaAutomation.AI.Skills.put/2`); a private question hands its own in the context's `:skills`, and
  in `:asked_for` the job its usage row names.
  """
  @spec request(struct(), map(), map(), String.t(), keyword()) :: map()
  def request(settings, data, context, system, extra \\ []) do
    workflow_id = workflow_id(context[:origin])
    trial? = is_binary(context[:trial])
    started_by = started_by(context[:started_by_kind])

    settings
    |> model()
    |> Map.merge(%{
      site_id: context[:site_id],
      system: system,
      messages: extra[:messages] || Prompt.messages(settings, data, context),
      max_tokens: settings.max_tokens,
      effort: Map.get(@efforts, settings.effort),
      asked_for: context[:asked_for],
      run_id: context[:run_id],
      step_id: context[:step_id],
      step_run_id: context[:step_run_id],
      workflow_id: if(not trial?, do: workflow_id),
      project_id: project_id(context[:site_id], workflow_id),
      scope: scope(context),
      visit: context[:visit] || 1,
      attempt: context[:attempt] || 1,
      actor_id: actor_id(context[:actor]),
      started_by_kind: started_by,
      trigger_id: context[:trigger_id],
      attended?: started_by == :person,
      group_budgets: group_budgets(context, trial?),
      trial?: trial?,
      final_errors?: true
    })
    |> Map.merge(Map.new(extra))
    |> reader(context)
    |> Skills.put(context[:skills] || settings.skills)
    |> own_agent(settings, context)
  end

  # A step that asks for typed values out of words from outside is a reader.
  defp reader(%{schema: _shape} = request, context) do
    case Origin.touched(context[:origin]) do
      [] -> request
      _marks -> Map.put(request, :reader, true)
    end
  end

  defp reader(request, _context), do: request

  # A trial of an eval suite is paid by the site, so no budget of the workflow holds it, a group's too.
  defp group_budgets(_context, true), do: []
  defp group_budgets(context, false), do: context[:group_budgets] || []

  defp own_agent(request, %{work: work} = settings, context) when work in ["mine", "server"] do
    own =
      settings
      |> Map.take([:agent, :machine, :hours, :if_off, :trusted])
      |> Map.merge(%{context: context, runs_on: runs_on(settings)})
      |> on_machine()

    Map.put(request, :own_agent, own)
  end

  defp own_agent(request, _settings, _context), do: request

  # A machine by name is the choice of how the step gets there and of whose agent it is too.
  defp on_machine(%{runs_on: :server} = own), do: %{own | machine: nil}
  defp on_machine(%{machine: none} = own) when none in [nil, ""], do: %{own | machine: nil}
  defp on_machine(own), do: %{own | agent: nil, runs_on: nil}

  defp runs_on(%{work: "server"}), do: :server
  defp runs_on(%{reach: "push"}), do: :runner
  defp runs_on(_own_agent_pulls), do: :mcp

  # The scope its usage rows' keys begin with: a woken piece's own.
  defp scope(%{scope: scope, piece_id: id}) when is_binary(scope) and is_binary(id) do
    case Regex.run(~r/:resume(:s\d+)?\z/, id) do
      [woke | _slice] -> scope <> woke
      nil -> scope
    end
  end

  defp scope(context), do: context[:scope]

  defp model(%{model_id: id}) when is_binary(id), do: %{model_id: id}
  defp model(%{job: job}), do: %{job: job}

  defp workflow_id(%{workflow_id: id}), do: id
  defp workflow_id(%{"workflow_id" => id}), do: id
  defp workflow_id(_origin), do: nil

  defp started_by(kind) when is_atom(kind) and not is_nil(kind), do: kind
  defp started_by(_kind), do: :person

  defp actor_id(%{id: id}), do: id
  defp actor_id(_actor), do: nil

  @doc "The project of the workflow `workflow_id` of `site_id`, whose budget its calls count against: one read, none without a workflow."
  @spec project_id(String.t() | nil, String.t() | nil) :: String.t() | nil
  def project_id(site_id, workflow_id) when is_binary(site_id) and is_binary(workflow_id) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:project_id])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{project_id: project_id}} -> project_id
      _none -> nil
    end
  end

  def project_id(_site_id, _workflow_id), do: nil

  @doc """
  In a sandbox run that did not pick "Run it for real", the step's written-down answer: the
  `outcome` given, its `c:MishkaAutomation.StepType.sample/2` with `"recorded"`, `"would"` (its
  `c:MishkaAutomation.StepType.preview/2`) and `"sample"`, as the sandbox writes down a step with
  an effect. `:call` otherwise: the step calls its model.

  A step that is to read notes first (`notes.on`, `MishkaAutomation.AI.StepType.PromptFields`) and was
  handed none, though the site's step pipeline has "Add notes and lessons" on, is not asked: the
  pipeline's plugins could not run at that moment, and an answer written without its notes looks
  right and is wrong. The step fails with that said, and its retry rule applies.
  """
  @spec sandbox(module(), struct(), map(), map(), String.t()) ::
          :call | {:ok, map()} | {:error, map()}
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

  def sandbox(_module, settings, _data, context, _outcome) do
    case unread?(settings, context) do
      true ->
        {:error,
         %{
           message:
             gettext(
               "The notes it reads first could not be read just now. Try again in a moment."
             ),
           retryable: true
         }}

      false ->
        :call
    end
  end

  # A step that goes on (from a wait or a checkpoint) keeps what it read before.
  defp unread?(%{notes: %{on: true, given: nil}}, %{run_id: run_id, site_id: site_id} = context)
       when is_binary(run_id) do
    is_nil(context[:resume]) and is_nil(context[:checkpoint]) and
      Pipeline.on?(Events.step_before_run(), AddNotesAndLessons, site_id)
  end

  defp unread?(_settings, _context), do: false

  @doc "The words of the Setup fields every AI step shares (`MishkaAutomation.AI.StepType.CallFields`)."
  @spec labels() :: %{atom() => String.t()}
  def labels,
    do: %{
      job: gettext("Whose model answers"),
      model_id: gettext("Or this model"),
      effort: gettext("How hard it thinks"),
      instructions: gettext("Instructions"),
      prompt: gettext("What it asks"),
      picture: gettext("A picture it looks at"),
      max_tokens: gettext("Longest answer (tokens)"),
      skills: gettext("Skills"),
      work: gettext("Who does the work"),
      agent: gettext("Your agent"),
      hours: gettext("Waits for your machine"),
      if_off: gettext("If the machine is off"),
      trusted: gettext("Any machine may take it")
    }

  @doc "What its author reads before a sandbox try: a run for real calls the model and spends."
  @spec sandbox_warnings(map()) :: [String.t()]
  def sandbox_warnings(%{sandbox: "run"}),
    do: [gettext("Run it for real calls the model and counts against the site's budgets.")]

  def sandbox_warnings(_context), do: []

  @doc """
  What a note keeps of the values `named` a step answered (`c:MishkaAutomation.StepType.note_text/1`), a line
  each by its name; nil for none.

      iex> MishkaAutomation.AI.Step.note_lines(%{"total" => 12, "shop" => "Kiln"})
      "shop: Kiln\\ntotal: 12"
  """
  @spec note_lines(map() | nil) :: String.t() | nil
  def note_lines(named) when is_map(named) and named != %{},
    do:
      named
      |> Enum.sort()
      |> Enum.map_join("\n", fn {name, value} -> "#{name}: #{told(value)}" end)

  def note_lines(_none), do: nil

  defp told(value) when is_binary(value), do: value
  defp told(value), do: JSON.encode!(value)

  @doc "The values of `output` a step's own fields hold, without what every AI step adds to it."
  @spec own_values(map()) :: map()
  def own_values(output), do: Map.drop(output, @meta)

  @doc """
  What a step's sandbox preview shows: the model it names, the system prompt and the prompt as
  they would be sent, and its output cap. No key is in any of them. A step with no `prompt` of its
  own hands on what it would send (`prompt`).
  """
  @spec preview(struct(), map(), String.t(), String.t() | nil) :: map()
  def preview(settings, context, system, prompt \\ nil) do
    %{
      "model" => settings.model_id || settings.job,
      "effort" => settings.effort,
      "system" => system,
      "prompt" => prompt || Prompt.asked(settings, context[:data] || %{}, context),
      "skills" => settings.skills,
      "max_tokens" => settings.max_tokens
    }
    |> with_picture(settings, context)
  end

  defp with_picture(preview, settings, context) do
    case Picture.looks?(settings) do
      true ->
        Map.put(preview, "picture", Helpers.written(settings.picture, context[:data] || %{}))

      false ->
        preview
    end
  end

  @doc """
  Asks for text (`MishkaAutomation.AI.Call.text/2`), for a step that keeps the skill reads a
  slow-down stopped in its own checkpoint: it goes on from `so_far`
  (`MishkaAutomation.AI.Skills.ask/3`), and a slow-down after a read is
  `{:snooze, seconds, so_far}`.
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
  What the piece that waited on a slow-down, or for room in a budget, kept (`finish/2`), when this
  piece woke from that wait: the answers before the call that was stopped, and that call's
  finished skill reads. A woken piece reads the saved Durable answer of the piece before it (one
  read, only after a wait); every other piece reads nothing.
  """
  @spec kept(map()) :: kept()
  def kept(%{piece_id: id}) when is_binary(id) do
    with waited when is_binary(waited) <- Engine.Piece.before(id),
         {:ok, ref} <- Durable.ref(Engine.instance(), waited),
         {:ok, %{kept: %{answers: _answers, so_far: _so_far} = kept}} <-
           Durable.result(Engine.instance(), ref) do
      kept
    else
      _none -> @nothing
    end
  end

  def kept(_context), do: @nothing

  @doc """
  Makes the call `call` (`MishkaAutomation.AI.Call.text/2` or `object/2`) of `request` after the
  step's answers `before` it, going on from what the piece before this one `kept` (`kept/1`): a
  first answer it kept is not asked for again, and a call it slowed down goes on from its
  finished skill reads (`MishkaAutomation.AI.Skills.ask/3`). A slow-down now is
  `{:snooze, seconds, kept}`, and a call a budget holds `{:held, hold, kept}`, which `finish/2` saves
  for the woken piece.

  The first ask of a reader of words from outside (`reader: true`) goes to the plugins that read in the model's place
  (`MishkaAutomation.Guard.Reader.answered/1`).

  A step whose work a person's own agent does asks it instead (`MishkaAutomation.AI.OwnAgent`):
  `{:outside, wait}` until it answered.
  """
  @spec ask(map(), (map() -> Call.result()), kept(), [Answer.t()]) ::
          Call.result() | snoozed() | {:outside, map()} | {:error, map()}
  def ask(%{own_agent: _own} = request, call, kept, before) do
    case OwnAgent.ask(request, before) do
      {:model, instead_of} ->
        request |> Map.delete(:own_agent) |> ask(call, kept, before) |> instead(instead_of)

      told ->
        told
    end
  end

  def ask(_request, _call, %{answers: [answer | _later]}, []), do: {:ok, answer}

  def ask(%{reader: true} = request, call, kept, []) do
    case Reader.answered(request) do
      nil -> request |> Map.delete(:reader) |> ask(call, kept, [])
      object -> {:ok, read(object)}
    end
  end

  # The mark of a reader is this module's own: no call takes it.
  def ask(%{reader: true} = request, call, kept, before),
    do: request |> Map.delete(:reader) |> ask(call, kept, before)

  def ask(request, call, kept, before) do
    so_far = if length(kept.answers) == length(before), do: kept.so_far

    case Skills.ask(request, call, so_far) do
      {stopped, why} when stopped in [:snooze, :held] ->
        {stopped, why, %{answers: before, so_far: so_far}}

      {stopped, why, so_far} when stopped in [:snooze, :held] ->
        {stopped, why, %{answers: before, so_far: so_far}}

      result ->
        result
    end
  end

  defp read(object) do
    %Answer{
      object: object,
      stop: :stop,
      usage: @free,
      model: gettext("A reader of an extension"),
      provider: "guard_reader",
      at: DateTime.utc_now()
    }
  end

  # The answer of the model says for which agent it answers, and why.
  defp instead({:ok, %{fell_back: nil} = answer}, %{} = instead_of),
    do: {:ok, %{answer | fell_back: instead_of}}

  defp instead(result, _nobody), do: result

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
  @spec finish(done() | snoozed() | {:outside, map()} | {:error, map()} | Call.result(), map()) ::
          {:ok, map()} | {:error, term()}
  def finish({:done, outcome, output, answers, card}, _context) do
    done = %{
      outcome: outcome,
      output: Map.merge(output, meta(answers, card)),
      log: Enum.map(answers, &call_line/1)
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

  def finish({:snooze, seconds}, context), do: finish({:snooze, seconds, @nothing}, context)

  def finish({:snooze, seconds, _kept}, %{resume: resume} = _context)
      when is_map(resume) and not is_map_key(resume, "budget"),
      do:
        {:error,
         gettext(
           "The model's provider asked to wait {$seconds} seconds again: this try ends and the step's retry decides.",
           seconds: seconds
         )}

  def finish({:snooze, seconds, kept}, context) do
    until = DateTime.add(context[:now] || DateTime.utc_now(), seconds, :second)
    {:ok, %{wait: %{until: until}, kept: kept}}
  end

  def finish({:held, hold}, context), do: finish({:held, hold, @nothing}, context)

  def finish({:held, %{id: id, said: sentence}, _kept}, %{sandbox: true}),
    do:
      {:error,
       %{message: sentence, retryable: false, why: :stopped, call_stopped_by: %{"id" => id}}}

  def finish({:held, hold, kept}, _context), do: {:ok, %{wait: %{budget: hold}, kept: kept}}

  def finish({:outside, wait}, _context), do: {:ok, %{wait: %{outside: wait}}}

  # A call says itself which of its errors the same call would meet again.
  def finish({:error, _sentence_or_final} = failed, _context), do: failed

  defp meta(answers, card) do
    %{
      "model" => List.last(answers).model,
      "fell_back" => Enum.find_value(answers, &fell_back(&1.fell_back)),
      "usage" => Enum.reduce(answers, @usage, &summed/2),
      "card" => card
    }
    |> Map.merge(files_read(List.last(answers).files_read))
  end

  defp files_read([]), do: %{}
  defp files_read(files), do: %{"files_read" => files}

  @doc "Why another model answered (`fell_back` of an answer) as a row or an output keeps it; nil for none."
  @spec fell_back(map() | nil) :: map() | nil
  def fell_back(%{from: from, why: why} = fell_back),
    do: %{"from" => from, "why" => to_string(why), "said" => fell_back[:said]}

  def fell_back(_none), do: nil

  defp summed(%{usage: usage}, sum) do
    %{
      "tokens_in" => sum["tokens_in"] + usage.tokens_in,
      "tokens_out" => sum["tokens_out"] + usage.tokens_out,
      "cache_read" => sum["cache_read"] + usage.cache_read,
      "cache_write" => sum["cache_write"] + usage.cache_write,
      "reasoning" => sum["reasoning"] + usage.reasoning,
      "cost" => cost(sum["cost"], usage.cost),
      "unpriced_calls" => sum["unpriced_calls"] + unpriced(usage)
    }
  end

  defp unpriced(%{cost_from: from}) when from in [:none, :partial], do: 1
  defp unpriced(_priced), do: 0

  defp cost(nil, cost), do: cost
  defp cost(sum, nil), do: sum
  defp cost(sum, cost), do: sum + cost

  @doc "The line a step's log says of one model call: its model, its tokens, its cost and when it answered."
  @spec call_line(Answer.t()) :: map()
  def call_line(%Answer{usage: usage, model: model} = answer) do
    said =
      said(usage.cache_read,
        model: model,
        in: usage.tokens_in + usage.cache_read + usage.cache_write,
        out: usage.tokens_out,
        read: usage.cache_read,
        cost: dollars(usage.cost, unpriced(usage))
      )

    %{
      at: answer.at,
      kind: "model_call",
      level: "info",
      message: said <> fell_back_said(answer.fell_back),
      meta: %{
        "model" => model,
        "provider" => answer.provider,
        "ms" => answer.ms,
        "tokens_in" => usage.tokens_in,
        "tokens_out" => usage.tokens_out,
        "cache_read" => usage.cache_read,
        "cost" => usage.cost,
        "fell_back" => answer.fell_back && to_string(answer.fell_back.from)
      }
    }
  end

  # Every token in, as the Cost and Turns tabs count them, with those read from the cache named.
  defp said(0, told),
    do: gettext("{$model} answered: {$in :number} tokens in, {$out :number} out, {$cost}.", told)

  defp said(_read, told),
    do:
      gettext(
        "{$model} answered: {$in :number} tokens in ({$read :number} from the cache), {$out :number} out, {$cost}.",
        told
      )

  defp fell_back_said(%{said: said}) when is_binary(said) and said != "", do: " " <> said

  defp fell_back_said(%{from: from}),
    do: " " <> gettext("It fell back from {$from}.", from: from)

  defp fell_back_said(_none), do: ""

  @doc """
  A cost in US dollars as a person reads it: `$0.000123`, `$0.000123+` when `unpriced` of its calls
  have no full price, or "no price" (`MishkaAutomation.Spend.Words`).
  """
  @spec dollars(number() | nil, non_neg_integer()) :: String.t()
  def dollars(nil, _unpriced), do: Words.none()
  def dollars(cost, unpriced), do: (cost / 1) |> Decimal.from_float() |> Words.cost(unpriced, 6)

  @doc """
  The card a decision after the step shows (`MishkaAutomation.Decisions.Card`): the step's own
  `chips` first, then the model; as evidence, `proof` first, then the model, the cost and a
  fallback; and its "Look at it" (`look`, or nil).
  """
  @spec card([Answer.t()], [String.t()], [map()], map() | nil) :: map()
  def card(answers, chips, proof, look) do
    last = List.last(answers)
    cost = Enum.reduce(answers, nil, &cost(&2, &1.usage.cost))
    unpriced = Enum.sum_by(answers, &unpriced(&1.usage))
    from = Enum.find_value(answers, &fell_back(&1.fell_back))

    %{
      "chips" => (chips ++ [last.model]) |> Enum.map(&String.slice(&1, 0, 60)) |> Enum.take(8),
      "proof" =>
        proof ++
          (OwnAgent.proof(last) ||
             [
               %{"text" => gettext("Model"), "value" => short(last.model), "tone" => "ok"},
               %{"text" => gettext("Cost"), "value" => dollars(cost, unpriced), "tone" => "ok"}
             ]) ++ fell_back_proof(from),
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
