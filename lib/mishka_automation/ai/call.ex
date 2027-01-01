# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Call do
  @moduledoc """
  The one place a model is called (`docs/ai.md`, #256). Every AI step, the conformance test,
  "Test it" and Knowledge's later model work go through it, so the key, the limits, the usage row
  and the telemetry are the same everywhere.

      {:ok, %Answer{text: text}} =
        Call.text(%{site_id: site.id, job: "writing", system: "You write short notes.",
                    messages: [%{role: "user", content: "Two words for hello."}]})

      {:ok, %Answer{object: %Verdict{}}} = Call.object(%{... , schema: Verdict})
      {:ok, %Answer{text: text}} = Call.stream(request, on_chunk: &send(pid, {:chunk, &1}))
      {:ok, %Answer{replay: replay}} = Call.turn(%{request | context: messages, tools: tools})

  Each takes one `MishkaAutomation.AI.Call.Request` (a map is built through its `builder/1`) and
  answers:

    * `{:ok, %MishkaAutomation.AI.Call.Answer{}}`;
    * `{:refused, sentence}`: the model refused (Anthropic's `refusal` stop reason, an OpenAI
      refusal or content filter) and no fallback answered;
    * `{:snooze, seconds}`: the provider asked to slow down (429, 503, 529) or the provider is over
      its requests or tokens a minute (`MishkaAutomation.AI.Limits`); the caller's job waits and
      tries again, nothing sleeps here;
    * `{:held, hold}`: a budget or a provider's cap has no room for the call now, and the request
      names its `step_run_id`, so its step may wait for room: the id of what holds it, the call's
      worst case and the sentence. Any other caller gets `{:error, sentence}`;
    * `{:error, sentence}`: anything else. No sentence holds a key. A request with `final_errors?`
      (a step's, `MishkaAutomation.AI.Step.request/5`) gets `{:error, t:final/0}` for an error the same
      call would meet again: one that was stopped before it was sent, or that the provider turned
      down (`MishkaAutomation.AI.Said.turned_down?/1`). Nobody reads that out of the sentence, which
      is in the language of the site.

  ## What it resolves, in order

    1. The model: the job's (`MishkaAutomation.AI.Models.for_job/3`, with its effort, its
       fallback and every key it may try) or the named model's (`for_model/3`).
    2. The plugins of `"automation:ai:before_call"`, handed `%{kind:, request:, site_id:, job:,
       provider:, model:, effort:, fallback:, fall_back: nil, stop: nil, call_stopped_by: nil, hold: nil}` (`kind` is `:text`,
       `:object`, `:stream` or `:turn`; `effort` the job's, or the request's over it): a plugin stops the call with a sentence in
       `stop` (in `call_stopped_by` what stopped it, `t:MishkaAutomation.Spend.Gate.call_stopped_by/0`, which the row
       of its step keeps, and in `hold` what may give it room again, `t:hold/0`), changes the request (a redaction, a policy), or moves the call to the job's
       fallback with `fall_back: %{why: atom, said: sentence}` (the budget gate at a warning
       line, `MishkaAutomation.AI.Hooks.BudgetGate`, #258): the answer then says
       `fell_back: %{from:, why:, said:}`, for the step's log. A fallback that cannot be used
       leaves the call on its own model. The changed request is what is sent: when a plugin
       changed what picks the model (`site_id`, `job`, `model_id`, `fallback_id`, `attended?` or `effort`), the
       model, its provider and its keys are resolved again for it first. A plugin that raises,
       or plugins that cannot run, hold the call (`{:error, "Held: a plugin failed: …"}`, naming
       the plugin): it is never sent.
    3. The provider's address (`MishkaAutomation.AI.Auth.address/1`: the row's `base_url`, else its
       kind's), and its requests and tokens a minute.
    4. Its keys, in order: each opened for this one call (`MishkaAutomation.AI.Auth.key/2`); a key
       the provider refuses (401, 403) or holds over its limit (429) tells
       `[:mishka_cms, :automation_ai, :key_refused]` and the next key is tried.
    5. The call, through ReqLLM with everything given per call: `api_key:`, `base_url:`,
       `max_retries: 0`, `receive_timeout:` (the provider's `timeout`), and
       `req_http_options: [headers: …]` (`MishkaAutomation.AI.Provider.headers/3`: the user agent,
       the row's headers, the plugin's, and the row's session header with a stable id: `run_id:step_id`,
       or a hash of the site and the request's `conversation`). Nothing is put in ReqLLM's global
       config, and a key is never read from the host's environment. The call runs inside
       `MishkaAutomation.AI.Auth.unlogged/2`, so no log line written meanwhile, ReqLLM's own
       included, holds its key.

  ## Tries after a failure

  A failure that may pass on its own (`MishkaAutomation.AI.Said.passing?/1`: no answer in time, a
  server error, a broken connection) is tried again in place, up to the provider's `tries`, before
  it counts as failed:

    * the wait before each next try doubles, from one second to at most eight (`try_wait` in
      `config :mishka_automation, MishkaAutomation.AI.Call, try_wait: 1000` is the first one, in
      milliseconds): with the default two tries, three seconds in all, and never more than 23;
    * each try is a call of its own: it passes the plugins of `"automation:ai:before_call"` again
      (the budget gate holds its worst case, or stops it; what they change is left out, since the
      request already carries it from the first try), counts in the provider's requests a
      minute, and tells `[:mishka_cms, :automation_ai, :tried_again]`;
    * a stream that already gave its `on_chunk` a piece of text is never started again, nor moved
      to the fallback: it fails with the provider's reason;
    * a stream that broke after the provider counted its prompt was billed for it, so that try
      keeps a usage row of its own;
    * once the tries are spent the job's fallback is asked, with the tries of its own provider,
      and its answer says `fell_back: %{from:, why: :failed}`. `tries: 0` asks once.

  A slow down (429, 503, 529) is never waited for here: it answers `{:snooze, seconds}` and the
  caller's job waits. The tries of a step end with the step's own time limit
  (`MishkaAutomation.Engine.Limits`).

  ## The Claude API rules (#18)

    * Thinking is set by the job's effort (`reasoning_effort:`), sent only to a model that can
      think (`abilities.thinking`). ReqLLM sends a model that thinks adaptively (the newest Claude
      models, `adaptive_thinking_required?` from `llm_db`) `thinking: {type: "adaptive"}` with
      `output_config.effort`, never a thinking budget; an older model that thinks with a budget
      (`claude-sonnet-4-5`) gets ReqLLM's `thinking: {type: "enabled", budget_tokens: …}` for the
      effort instead. A model's abilities are `MishkaAutomation.AI.Provider.model_abilities/3`'s:
      a model added by hand thinks when `llm_db` says so at the provider of the row's address
      (OpenCode Go's `deepseek-v4.1-flash`, on both wires).
    * `max_tokens` is the answer's budget: a model that thinks is sent the room its thinking
      needs, on top of it on the OpenAI chat wire and above its thinking budget on the Messages
      wire (`MishkaAutomation.AI.Provider.most_tokens/4`). An answer cut at `max_tokens` with no text,
      no tool call and no object (the model thought until the cap) is
      `{:error, "The model used all its tokens thinking and gave no answer; …"}`, never an empty
      answer; its usage row is kept, since the provider billed it.
    * Typed output goes through the output format: `anthropic_structured_output_mode:
      :json_schema` and `openai_structured_output_mode: :json_schema`, so the schema is sent as
      `output_config.format` (Messages) or `response_format` (chat completions), never as a forced
      tool choice. The schema is the request's guarded_struct module, read through
      `Jido.Joi.from/2` (`Jido.Joi.GuardedStruct`), and the answer is built by its `builder/1`;
      or a JSON schema map (an extract step's fields a person added), whose answer comes back
      as the map the model wrote, for the caller to check.
    * A refusal answers `{:refused, sentence}` and the call is made once more on the job's
      fallback model; the answer then says `fell_back: %{from:, why: :refusal}`. The fallback
      call passes the plugins of `"automation:ai:before_call"` too (the budget gate holds its
      worst case, or stops it as any call); it stays on the fallback model. A fallback that did not
      pass Safety is never asked, nor by the provider itself: the call ends as its own model did, and
      says so (`MishkaAutomation.AI.Models.left_out/1`).
    * A model whose provider may ask another of its own models when it refuses
      (`c:MishkaAutomation.AI.Provider.server_fallback/1`: the newest Claude models) is sent
      `fallbacks: "default"` with its beta header for text and typed output, on the Messages wire
      (`MishkaAutomation.AI.Call.Wire`). The answer names the model that wrote it and says
      `fell_back: %{from:, why: :refusal}`; the refused attempt keeps a usage row of its own. When
      that model refuses too, the job's fallback is asked as above. It is not sent for a stream, for
      a call that names its model (a compared model, "Test it": that model answers or refuses),
      and for a job that must not share a model with another
      (`MishkaAutomation.ModelJob.apart/1`: writing and the judge).
    * The prompt's stable part (`system`, then the tools) comes first and the changing messages
      last; a model with the prompt cache (`abilities.prompt_cache`) on the Messages wire gets
      `anthropic_prompt_cache: true`, which marks the system prompt and the tools.
    * With more tools than `tool_search_after`, a model with tool search gets its tools deferred
      behind the search tool (`tool_search: %{variant: :bm25}`).

  ## Usage

  Every call that answered, refused or not, keeps its usage row through
  `MishkaAutomation.Spend.record/1`: tokens in (without the cached ones), out, cache read and
  write, reasoning; the cost from the provider's own number when it sends one
  (`cost_from: :provider`), else the tokens at the model's prices (`:price_list`). A model row
  with a price of its own prices its tokens in and out with it, and each kind it has no price for
  (cache reads and writes always: a row keeps no cache price) at the price `llm_db` lists for it;
  a kind used that neither prices counts 0 and the row says `cost_from: :partial` (a model added
  by hand that `llm_db` does not know, say a gateway's, with cache tokens). A row with no price of
  its own leaves the whole cost to `Spend.record/1`, which reads `llm_db` the same way. Its key is `run:step:visit:attempt:turn:call` (`call` 1 for a
  fallback), or a fresh one for a call with no run. The answer has that key whichever try got it,
  so a step run again after a crash counts once; a try that broke but was billed adds `:try:n`,
  and an attempt the provider's own fallback took over adds `:declined`.

  A call whose process is ended before it answered (its run was stopped, its step ran past its time)
  keeps a row too (`MishkaAutomation.Spend.Cut`, `:cut:<part>` at the end of its key): the tokens the
  provider had reported by then, priced as the least it cost (`:partial`), or a cost that is not
  known (`:none`), so no page and no budget reads it as free.

  ## The budget's hold

  When the call ends, however it ended (an answer, a refusal, an error, a snooze, a timeout or a
  plugin's stop), the calling process's hold on its budgets is let go
  (`MishkaAutomation.Spend.InFlight.release/0`): a hold never outlives its call.

  ## Events

    * `"automation:ai:before_call"` (above) and `"automation:ai:after_call"`, which reads
      `%{request:, answer:, site_id:}` once the call answered.

  ## Telemetry

    * A span `[:mishka_cms, :automation_ai, :call]` around each call: `:start` with `:site_id`,
      `:provider` (the row's slug), `:model` (its id) and `:job`; `:stop` adds the measurements
      `:tokens_in`, `:tokens_out` and `:cost` (US dollars) and the metadata `:outcome`
      (`:answered`, `:refused`, `:snoozed`, `:held`, `:failed`) and `:model` (the one that answered).
    * `[:mishka_cms, :automation_ai, :tried_again]` before a failed call is tried again:
      measurements `:wait` (milliseconds) and `:try` (1 for the first one after the failure),
      metadata `:site_id`, `:provider`, `:model` and `:job`.
    * `[:mishka_cms, :automation_ai, :refused]` when a model refuses (`:site_id`, `:model`,
      `:job`), `[:mishka_cms, :automation_ai, :fell_back]` when its fallback is asked (as
      `MishkaAutomation.AI.Models` tells it, `why: :refusal` or `:failed`), and
      `[:mishka_cms, :automation_ai, :key_refused]` when a key is refused (`:site_id`,
      `:provider`, `:key` its connection's name, `:why` `:refused` or `:limit`).

  Never a prompt, an answer or a key.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias MishkaAutomation.AI.{Auth, Limits, Models, Provider, Said}
  alias MishkaAutomation.AI.Call.{Answer, Request, Wire}
  alias MishkaAutomation.{Events, ModelJob, ModelProvider, Plugins, Spend}
  alias MishkaAutomation.Spend.{Cut, Gate, GroupCap, InFlight, Subject}
  alias MishkaInstaller.Event.Hook
  alias ReqLLM.{Context, StreamResponse}
  alias ReqLLM.Message.ContentPart
  alias ReqLLM.StreamResponse.MetadataHandle

  @chunks {__MODULE__, :turn_chunks}

  @call [:mishka_cms, :automation_ai, :call]
  @refused [:mishka_cms, :automation_ai, :refused]
  @key_refused [:mishka_cms, :automation_ai, :key_refused]
  @tried_again [:mishka_cms, :automation_ai, :tried_again]
  @longest_wait 8
  @before_call Events.ai_before_call()
  @after_call Events.ai_after_call()
  @million Decimal.new(1_000_000)

  @typedoc "What a call answers."
  @type result ::
          {:ok, Answer.t()}
          | {:refused, String.t()}
          | {:snooze, pos_integer()}
          | {:held, hold()}
          | {:error, String.t() | final()}

  @typedoc """
  An error the same call would meet again, as a step answers one: its sentence, and `why` it is
  final: `:stopped` by a budget, a cap or a plugin before it was sent (`call_stopped_by` says which), or
  `:turned_down` by the provider.
  """
  @type final :: %{
          required(:message) => String.t(),
          required(:retryable) => false,
          required(:why) => :stopped | :turned_down,
          optional(:call_stopped_by) => Gate.call_stopped_by()
        }

  @typedoc """
  What holds a call: the id of the budget or the model provider whose cap has no room for it, the
  call's worst case in US dollars, and the sentence that says so.
  """
  @type hold :: %{id: String.t(), amount: Decimal.t(), said: String.t()}

  @doc "The event a plugin stops or changes a call on, before it is sent."
  @spec before_event() :: String.t()
  def before_event, do: @before_call

  @doc "The event a plugin reads a call's answer on."
  @spec after_event() :: String.t()
  def after_event, do: @after_call

  @doc "The telemetry span of a call, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @call

  @doc "The telemetry event of a model's refusal."
  @spec refused_event() :: [atom()]
  def refused_event, do: @refused

  @doc "The telemetry event of a key the provider refused."
  @spec key_refused_event() :: [atom()]
  def key_refused_event, do: @key_refused

  @doc "The telemetry event of a failed call tried again, see the moduledoc."
  @spec tried_again_event() :: [atom()]
  def tried_again_event, do: @tried_again

  @doc """
  The model's answer as text, see the moduledoc. `on_failed` (in `opts` of every call) is called with
  the HTTP status of each answer of the provider that failed it, nil for one that did not answer, so
  who asks need not read it out of a sentence.
  """
  @spec text(Request.t() | map(), keyword()) :: result()
  def text(request, opts \\ []), do: call(:text, request, opts)

  @doc "The model's answer as the request's `schema`, built by its `builder/1`."
  @spec object(Request.t() | map(), keyword()) :: result()
  def object(request, opts \\ []), do: call(:object, request, opts)

  @doc """
  The model's answer streamed: `on_chunk` (in `opts`) is called with each piece of text in order
  as it arrives, and the whole answer, with its usage, is answered at the end. Without an
  `on_chunk` of one argument it answers `{:error, sentence}` and calls nothing.
  """
  @spec stream(Request.t() | map(), keyword()) :: result()
  def stream(request, opts), do: call(:stream, request, opts)

  @doc """
  One turn of a conversation that keeps its own messages (an agent's tool loop,
  `MishkaAutomation.AI.StepType.Agent`): the request's `context` (ReqLLM messages, with their tool
  calls, tool results and reasoning, sent as they are after `system`) and its `tools`, streamed.
  Everything a call does holds for it (the model, the plugins and the budget gate, the keys, the
  usage row, the telemetry). `on_chunk` in `opts`, when given, is called with each piece of text
  as it arrives, and `on_asked` with the model's `:model_id` (its row), `:model` and `:provider`
  (its slug) each time a provider is about to be asked. The answer also keeps what the provider streamed, in `replay`
  (`%{chunks:, metadata:, message:}`), so the caller's loop reads the very chunks, and the
  assistant's message as the model that answered builds it, reasoning and tool calls included.
  """
  @spec turn(Request.t() | map(), keyword()) :: result()
  def turn(request, opts \\ []), do: call(:turn, request, opts)

  @doc """
  Keeps the usage row of a turn's call that was cut off with its server, when nobody was left to keep it
  (`MishkaAutomation.Spend.Cut`): `request` is what it was asked with, `model_id` the model's row, and `part` ends the
  row's key, so it is kept once. Nothing for a model the site has no more.
  """
  @spec cut_off(Request.t() | map(), String.t(), String.t()) :: :ok
  def cut_off(request, model_id, part) do
    with {:ok, asked} <- built(request, :turn),
         {:ok, chosen} <- Models.for_model(asked.site_id, model_id, started_by: started_by(asked)) do
      recorded(
        read_usage(%{}),
        %{kind: :turn, request: asked, chosen: chosen, call: 0, cut: true},
        false,
        Cut.suffix() <> part
      )
    end

    :ok
  end

  @doc """
  The ReqLLM model `request` is sent to now: its job's model, or the one it names, on its
  provider, as `turn/2` would pick it before the plugins run. For a loop that needs the model
  before its first call (`AshAi.ToolLoop`'s `model`); no call is made. `{:error, sentence}` when
  no model may answer.
  """
  @spec model_spec(Request.t() | map()) :: {:ok, term()} | {:error, String.t()}
  def model_spec(request) do
    with {:ok, asked} <- built(request, :turn),
         {:ok, %{provider: provider, model: model}} <- chosen(asked),
         {:ok, plugin} <- plugin(provider) do
      {:ok, plugin.spec(ModelProvider.as_map(provider), model.model_id)}
    end
  end

  defp call(kind, attrs, opts) do
    kind
    |> made(attrs, opts)
    |> tap(fn _result -> InFlight.release() end)
  end

  defp made(kind, attrs, opts) do
    with {:ok, asked} <- built(attrs, kind),
         :ok <- chunked(kind, opts),
         {:ok, chosen} <- chosen(asked),
         {:ok, request, chosen} <- before_call(kind, asked, chosen) do
      began = System.monotonic_time(:millisecond)

      start = %{
        site_id: request.site_id,
        provider: chosen.provider.slug,
        model: chosen.model.model_id,
        job: request.job
      }

      result =
        :telemetry.span(@call, start, fn ->
          result = kind |> asked(request, chosen, opts) |> timed(began)
          {result, measured(result), Map.merge(start, outcome(result))}
        end)

      read(result, request)
    end
  end

  defp built(%Request{} = request, kind), do: shaped(request, kind)

  defp built(attrs, kind) do
    case Request.builder(attrs) do
      {:ok, request} -> shaped(request, kind)
      {:error, errors} -> {:error, invalid(errors)}
    end
  end

  defp shaped(%Request{schema: nil}, :object),
    do: {:error, plain("default", gettext_noop("Typed output needs its schema."), [])}

  defp shaped(request, _kind), do: {:ok, request}

  defp chunked(:stream, opts) do
    case Keyword.get(opts, :on_chunk) do
      on_chunk when is_function(on_chunk, 1) ->
        :ok

      _none ->
        {:error,
         plain("default", gettext_noop("A stream needs its on_chunk function of one piece."), [])}
    end
  end

  defp chunked(_kind, _opts), do: :ok

  defp invalid([%{message: message} | _rest]) when is_binary(message),
    do: plain("default", gettext_noop("This call cannot be made: {$why}"), why: message)

  defp invalid(_errors),
    do: plain("default", gettext_noop("This call cannot be made: {$why}"), why: "?")

  ## The model

  defp chosen(%Request{} = request) do
    started_by = if request.attended?, do: :person, else: :itself

    case request do
      %{job: job} when is_binary(job) ->
        Models.for_job(request.site_id, job, started_by: started_by)

      %{model_id: id} ->
        Models.for_model(request.site_id, id,
          started_by: started_by,
          fallback: request.fallback_id
        )
    end
    |> case do
      {:ok, chosen} -> {:ok, Map.update!(chosen, :effort, &(request.effort || &1))}
      {:error, why} -> {:error, Models.unusable(why)}
    end
  end

  # A plugin of `"automation:ai:before_call"` that changed what picks the model (the budget gate
  # moving a call to the job's fallback) is sent on the model it now names.
  @picks [:site_id, :job, :model_id, :fallback_id, :attended?, :effort]

  defp again(changed, asked, chosen) do
    case Map.take(changed, @picks) == Map.take(asked, @picks) do
      true -> {:ok, changed, chosen}
      false -> with {:ok, chosen} <- chosen(changed), do: {:ok, changed, chosen}
    end
  end

  ## The plugins

  defp before_call(kind, request, chosen) do
    case passed(kind, request, chosen, chosen.fallback) do
      {:ok, changed, data} -> changed |> again(request, chosen) |> placed(data)
      {:stopped, sentence, by} -> {:error, stopped_for_good(sentence, by, request)}
      held -> held
    end
  end

  # A fallback, and each new try, passes the plugins as a call of its own, with no fallback to move
  # to, and stays on its model.
  defp before_next(kind, request, chosen) do
    case passed(kind, request, chosen, nil) do
      {:ok, changed, _data} -> {:ok, changed, chosen}
      {:stopped, sentence, by} -> {:error, stopped_for_good(sentence, by, request)}
      held -> held
    end
  end

  defp stopped_for_good(sentence, by, request) do
    case final(sentence, :stopped, request) do
      %{} = error -> Map.put(error, :call_stopped_by, by)
      sentence -> sentence
    end
  end

  defp final(sentence, why, %{final_errors?: true}),
    do: %{message: sentence, retryable: false, why: why}

  defp final(sentence, _why, _request), do: sentence

  @doc """
  Runs the plugins of `before_event/0` on a call of `kind`, before it is sent: the one path every
  call to a model provider passes, Knowledge's embeds, reranks and recordings among them
  (`MishkaAutomation.AI.OnProvider`). `chosen` holds the `provider`, the `model` and the `effort`
  (for a recording, `price_minute` too);
  `fallback` is the model the call may move to, or nil.

  Answers the request as the plugins left it with what they said, or why the call is not sent:
  `{:held, hold}` for a step of a run that can wait for room, else `{:error, sentence}`. The
  budget gate's hold is this process's until its usage row is kept or
  `MishkaAutomation.Spend.InFlight.release/0`.
  """
  @spec checked(atom(), Request.t(), map(), struct() | nil) ::
          {:ok, Request.t(), map()} | {:held, hold()} | {:error, String.t()}
  def checked(kind, request, chosen, fallback) do
    with {:stopped, sentence, _by} <- passed(kind, request, chosen, fallback),
         do: {:error, sentence}
  end

  defp passed(kind, request, chosen, fallback) do
    data = %{
      kind: kind,
      request: request,
      site_id: request.site_id,
      job: request.job,
      provider: chosen.provider,
      model: chosen.model,
      effort: chosen.effort,
      price_minute: chosen[:price_minute],
      fallback: fallback,
      server_fallback: server_fallback(kind, request, chosen),
      fallback_server_fallback: fallback && server_fallback(kind, request, on_fallback(fallback)),
      fall_back: nil,
      stop: nil,
      call_stopped_by: nil,
      hold: nil
    }

    case MishkaAutomation.Helpers.Chain.run(@before_call, data) do
      %{stop: stop} = data when is_binary(stop) and stop != "" ->
        stopped(data, request)

      %{request: %Request{} = changed} = data ->
        {:ok, changed, data}

      {:raised, plugin} ->
        {:stopped,
         plain("default", gettext_noop("Held: a plugin failed: {$plugin}."),
           plugin: inspect(plugin)
         ), %{}}

      :cannot_run ->
        {:stopped,
         plain(
           "default",
           gettext_noop("Held: the plugins that check model calls cannot run now."),
           []
         ), %{}}

      _other ->
        {:stopped, plain("default", gettext_noop("A plugin refused this call."), []), %{}}
    end
  end

  # Only a step of a run can wait for room.
  defp stopped(%{hold: %{} = hold}, %{step_run_id: id}) when is_binary(id), do: {:held, hold}

  defp stopped(%{stop: stop, call_stopped_by: %{} = by}, _request) when not is_struct(by),
    do: {:stopped, stop, by}

  defp stopped(%{stop: stop}, _request), do: {:stopped, stop, %{}}

  # The models the provider may ask itself when this call's model refuses: none for a stream
  # (`MishkaAutomation.AI.Call.Wire`), for a call that names its model, for a job that must
  # not share a model with another, and where one of them is the job's fallback that is left out.
  defp server_fallback(kind, %{job: job}, %{provider: %{wire: :anthropic} = provider} = chosen)
       when kind in [:text, :object] and is_binary(job) do
    with [] <- ModelJob.apart(job),
         {:ok, plugin} <- Provider.fetch(provider.kind),
         models = Provider.server_fallback(plugin, chosen.model.model_id),
         false <- chosen[:left_out] != nil and chosen.left_out.model_id in models do
      models
    else
      _apart -> []
    end
  end

  defp server_fallback(_kind, _request, _chosen), do: []

  defp on_fallback(fallback), do: %{model: fallback, provider: fallback.provider}

  defp placed({:ok, request, chosen}, data), do: {:ok, request, moved(chosen, request, data)}
  defp placed(error, _data), do: error

  defp moved(chosen, request, %{fall_back: %{why: why} = fall_back}) when is_atom(why) do
    opts = [site_id: request.site_id, job: request.job, started_by: started_by(request)]

    case Models.to_fallback(chosen, why, opts) do
      {:ok, moved} -> Map.put(moved, :said, Map.get(fall_back, :said))
      :error -> chosen
    end
  end

  defp moved(chosen, _request, _data), do: chosen

  @doc """
  Hands the answer of a call that answered to the plugins of `after_event/0`; answers `result`.
  """
  @spec read(result(), Request.t()) :: result()
  def read({:ok, answer} = result, request) do
    Hook.call(@after_call, %{request: request, answer: answer, site_id: request.site_id})
    result
  end

  def read(result, _request), do: result

  ## One model with its tries, then its fallback

  defp asked(kind, request, chosen, opts) do
    case tried(kind, request, chosen, 0, opts) do
      {:refused, sentence} ->
        fall_back(kind, request, chosen, :refusal, {:refused, sentence}, opts)

      {:failed, sentence} ->
        fall_back(kind, request, chosen, :failed, {:error, sentence}, opts)

      other ->
        other
    end
  end

  defp fell_back(%{fell_back: nil}), do: nil

  defp fell_back(%{fell_back: why, from: from} = chosen),
    do: Map.merge(%{from: from, why: why}, Map.take(chosen, [:said]))

  defp fall_back(_kind, _request, %{fallback: nil} = chosen, _why, ended, _opts),
    do: without(ended, chosen.left_out)

  defp fall_back(kind, request, %{fallback: fallback} = chosen, why, ended, opts) do
    told_fallback(request, chosen, fallback.model_id, why)

    # Safety may have failed it since the call began.
    with {:ok, %{model: %{safety: safety}} = again} when safety != :failed <-
           Models.for_model(request.site_id, fallback.id, started_by: started_by(request)),
         again =
           Map.merge(again, %{
             effort: chosen.effort,
             fell_back: why,
             from: chosen.model.model_id
           }),
         {:ok, request, again} <- before_next(kind, request, again),
         {:ok, answer} <- tried(kind, request, again, 1, opts) do
      {:ok, answer}
    else
      {:ok, %{model: left_out}} -> without(ended, left_out)
      {:refused, _again} when why == :refusal -> ended
      {:failed, sentence} -> {:error, sentence}
      {:error, unusable} when is_atom(unusable) -> ended
      other -> other
    end
  end

  # How a call ended, with the fallback that did not answer because Safety failed it.
  defp without({ended, sentence}, %{} = left_out),
    do: {ended, sentence <> " " <> Models.left_out(left_out)}

  defp without(ended, nil), do: ended

  defp told_fallback(request, chosen, fallback, why),
    do:
      :telemetry.execute(Models.fell_back_event(), %{count: 1}, %{
        site_id: request.site_id,
        job: request.job,
        model: chosen.model.model_id,
        fallback: fallback,
        why: why
      })

  # A model that reads no pictures is not asked about one: the job's fallback may read it.
  defp sees(request, %{provider: provider, model: model}) do
    case Enum.any?(request.messages || [], &(&1.pictures not in [nil, []])) and
           not Provider.reads_pictures?(provider, model) do
      true -> {:failed, Models.unusable(:no_pictures)}
      false -> :ok
    end
  end

  # `{:failed, sentence}` once every try of the provider's `tries` failed.
  defp tried(kind, request, chosen, call, opts, failed \\ 0) do
    with :ok <- sees(request, chosen),
         {:failed, _sentence} = ended <- once(kind, request, chosen, {call, failed}, opts) do
      case failed < ModelProvider.limits(chosen.provider)["tries"] do
        true -> try_again(kind, request, chosen, call, opts, failed + 1)
        false -> ended
      end
    end
  end

  defp try_again(kind, request, chosen, call, opts, failed) do
    wait = wait(failed)

    :telemetry.execute(@tried_again, %{wait: wait, try: failed}, %{
      site_id: request.site_id,
      provider: chosen.provider.slug,
      model: chosen.model.model_id,
      job: request.job
    })

    Process.sleep(wait)

    with {:ok, _same, _chosen} <- before_next(kind, request, chosen),
         do: tried(kind, request, chosen, call, opts, failed)
  end

  defp wait(failed),
    do: Keyword.get(env(), :try_wait, 1000) * min(Integer.pow(2, failed - 1), @longest_wait)

  defp started_by(%{attended?: true}), do: :person
  defp started_by(_request), do: :itself

  defp once(kind, request, %{provider: provider, model: model} = chosen, {call, failed}, opts) do
    with {:ok, plugin} <- plugin(provider),
         {:ok, base} <- Auth.address(provider.base_url || Plugins.values(plugin).base_url),
         :ok <- Limits.take(request.site_id, provider) do
      sent = %{
        kind: kind,
        request: request,
        chosen: chosen,
        plugin: plugin,
        base: base,
        call: call,
        failed: failed,
        server_fallback: server_fallback(kind, request, chosen),
        spec: plugin.spec(ModelProvider.as_map(provider), model.model_id),
        abilities:
          Provider.model_abilities(plugin, ModelProvider.as_map(provider), model.model_id),
        on_chunk: Keyword.get(opts, :on_chunk),
        on_failed: Keyword.get(opts, :on_failed),
        on_asked: Keyword.get(opts, :on_asked)
      }

      keyed(sent, keys(chosen))
    end
  end

  defp plugin(provider) do
    case Provider.fetch(provider.kind) do
      {:ok, plugin} ->
        {:ok, plugin}

      :error ->
        {:error,
         plain("default", gettext_noop("No plugin answers for the provider \"{$name}\" now."),
           name: provider.name
         )}
    end
  end

  defp keys(%{keys: []}), do: [nil]
  defp keys(%{keys: keys}), do: keys

  ## The keys, one by one

  defp keyed(sent, [name | others]) do
    case Auth.secret(sent.request.site_id, name, sent.base[:base_url]) do
      {:ok, secret, connection} ->
        asked_now(sent)

        sent
        |> cut()
        |> Cut.watched(fn -> with_key(sent, secret) end)
        |> tap(&Auth.noted(connection, &1))
        |> next(sent, name, others)

      {:error, sentence} ->
        next({:key_refused, sentence}, sent, name, others)
    end
  end

  defp asked_now(%{on_asked: on_asked, chosen: %{model: model, provider: provider}})
       when is_function(on_asked, 1),
       do: on_asked.(%{model_id: model.id, model: model.model_id, provider: provider.slug})

  defp asked_now(_sent), do: :ok

  defp with_key(sent, secret) do
    {waited, result} = Auth.timed(secret, fn -> sent(sent, secret) end)
    answered(result, Map.put(sent, :waited, waited), secret)
  end

  defp next({:key_refused, sentence}, sent, name, others) do
    key_refused(sent, name, :refused)

    case others do
      [] -> {:error, sentence}
      _more -> keyed(sent, others)
    end
  end

  defp next({:over_limit, seconds}, sent, name, others) do
    key_refused(sent, name, :limit)

    case others do
      [] -> {:snooze, seconds}
      _more -> keyed(sent, others)
    end
  end

  defp next(result, _sent, _name, _others), do: result

  defp key_refused(sent, name, why),
    do:
      :telemetry.execute(@key_refused, %{count: 1}, %{
        site_id: sent.request.site_id,
        provider: sent.chosen.provider.slug,
        key: name,
        why: why
      })

  ## The call itself

  defp sent(%{kind: :text} = sent, secret),
    do: ReqLLM.generate_text(sent.spec, context(sent.request), options(sent, secret))

  defp sent(%{kind: :object} = sent, secret) do
    with {:ok, schema} <- json_schema(sent.request.schema) do
      ReqLLM.generate_object(sent.spec, context(sent.request), schema, options(sent, secret))
    end
  end

  # A stream is read whole here, inside the key's unlogged span, and its chunks and metadata are
  # kept: a turn's loop rebuilds the assistant's message from them, and a stream that broke says by
  # them what it already told and used. ReqLLM reads the stream into its response (a stream that
  # fails midway answers its error); the provider's metadata stays readable through a handle of its
  # own until the call has it.
  defp sent(sent, secret) do
    with {:ok, streamed} <-
           ReqLLM.stream_text(sent.spec, context(sent.request), options(sent, secret)) do
      original = streamed.metadata_handle
      {:ok, proxy} = MetadataHandle.start_link(fn -> MetadataHandle.await(original) end)
      teed = Stream.each(streamed.stream, &kept_chunk(&1, sent.on_chunk))

      %{streamed | stream: teed, metadata_handle: proxy}
      |> StreamResponse.to_response()
      |> streamed(Process.delete(@chunks) || [], streamed)
    end
  end

  defp kept_chunk(chunk, on_chunk) do
    with %{usage: %{} = used} <- chunk.metadata, do: Cut.heard(used)
    Process.put(@chunks, [chunk | Process.get(@chunks, [])])
    told(chunk, on_chunk)
  end

  defp told(%ReqLLM.StreamChunk{type: :content, text: text}, on_chunk)
       when is_binary(text) and text != "" and is_function(on_chunk, 1),
       do: on_chunk.(text)

  defp told(_chunk, _on_chunk), do: :ok

  defp streamed({:ok, response}, chunks, streamed) do
    metadata = MetadataHandle.await(streamed.metadata_handle)
    StreamResponse.close(streamed)

    {:streamed, response,
     %{chunks: Enum.reverse(chunks), metadata: metadata, message: response.message}}
  end

  defp streamed({:error, error}, chunks, streamed) do
    StreamResponse.close(streamed)
    {:broke, error, chunks}
  end

  @doc "The JSON schema of the typed answer a request asks for: a map as it is, or a guarded_struct module's."
  @spec json_schema(module() | map()) :: {:ok, map()} | {:error, String.t()}
  def json_schema(schema) when is_map(schema) and not is_struct(schema), do: {:ok, schema}

  def json_schema(module) do
    case Jido.Joi.from(Jido.Joi.GuardedStruct, module) do
      {:ok, schema} ->
        {:ok, Jido.Joi.to_json_schema(schema)}

      {:error, reason} ->
        {:error,
         plain("default", gettext_noop("This shape cannot be asked of a model: {$why}"),
           why: inspect(reason)
         )}
    end
  end

  defp context(%Request{system: system, context: [_first | _rest] = context}),
    do: system |> prefixed(context) |> Context.new()

  defp context(%Request{system: system, messages: messages}) do
    messages
    |> Enum.map(fn
      %{role: "assistant", content: content} ->
        Context.assistant(content)

      %{pictures: [_one | _more] = pictures} = message ->
        pictures |> shown(message) |> Context.user()

      %{content: content} ->
        Context.user(content)
    end)
    |> then(&prefixed(system, &1))
    |> Context.new()
  end

  # The pictures come first: a model answers a question about one better when it saw it before.
  defp shown(pictures, %{content: content}),
    do:
      Enum.map(pictures, &ContentPart.image(&1.data, &1.media_type)) ++
        [ContentPart.text(content)]

  defp prefixed("", messages), do: messages
  defp prefixed(system, messages), do: [Context.system(system) | messages]

  defp options(%{chosen: chosen} = sent, secret) do
    timeout = ModelProvider.limits(chosen.provider)["timeout"] * 1000

    http =
      [headers: headers(sent), receive_timeout: timeout] ++ plugins(sent) ++ http_options()

    [api_key: secret, max_retries: 0, receive_timeout: timeout]
    |> Kernel.++(reached(sent, http))
    |> Kernel.++(max_tokens(sent))
    |> Kernel.++(effort(sent))
    |> Kernel.++(tools(sent))
    |> Kernel.++(provider_options(sent, secret))
  end

  defp reached(%{kind: kind, base: base}, http) when kind in [:text, :object],
    do: Auth.options(base, http)

  defp reached(%{base: base}, http), do: Auth.stream_options(base, http)

  defp http_options, do: Keyword.get(env(), :req_http_options, [])

  defp env, do: Application.get_env(:mishka_automation, __MODULE__, [])

  defp plugins(%{kind: kind, chosen: %{provider: %{wire: :anthropic}}} = sent)
       when kind in [:text, :object],
       do: [plugins: [Wire.plugin(fallbacks: sent.server_fallback != [])]]

  defp plugins(_sent), do: []

  defp headers(%{plugin: plugin, chosen: %{provider: provider}, request: request}),
    do: Provider.headers(plugin, ModelProvider.as_map(provider), %{session: session(request)})

  @doc """
  The stable id of the conversation of `request`, sent in its provider's session header:
  `run_id:step_id` for a step of a run, else a hash of its site and its `conversation`, else a
  fresh id for this one call.
  """
  @spec session(Request.t()) :: String.t()
  def session(%{run_id: run_id, step_id: step_id}) when is_binary(run_id) and is_binary(step_id),
    do: run_id <> ":" <> step_id

  def session(%{site_id: site_id, conversation: conversation}) when is_binary(conversation),
    do:
      :crypto.hash(:sha256, site_id <> ":" <> conversation)
      |> Base.encode16(case: :lower)
      |> binary_part(0, 32)

  def session(_request), do: Ecto.UUID.generate()

  defp max_tokens(%{request: request, abilities: abilities, chosen: chosen}) do
    case Provider.most_tokens(request.max_tokens, abilities, chosen.effort, chosen.provider.wire) do
      nil -> []
      most -> [max_tokens: most]
    end
  end

  defp effort(%{abilities: %{thinking: true}, chosen: %{effort: effort}}) when not is_nil(effort),
    do: [reasoning_effort: effort]

  defp effort(_sent), do: []

  defp tools(%{request: %{tools: []}}), do: []

  defp tools(%{
         request: %{tools: tools, tool_search_after: most},
         abilities: %{tool_search: true}
       })
       when length(tools) > most,
       do: [tools: Enum.map(tools, &deferred/1)]

  defp tools(%{request: %{tools: tools}}), do: [tools: tools]

  defp deferred(%ReqLLM.Tool{} = tool),
    do: %{
      tool
      | provider_options:
          Keyword.put(List.wrap(tool.provider_options), :anthropic, defer_loading: true)
    }

  defp deferred(tool), do: tool

  defp provider_options(sent, secret) do
    [
      {secret == "", {:auth_mode, :none}},
      {sent.chosen.provider.wire == :anthropic and sent.abilities.prompt_cache,
       {:anthropic_prompt_cache, true}},
      {sent.server_fallback != [], {:anthropic_beta, [Wire.beta()]}},
      {searching?(sent), {:tool_search, %{variant: :bm25}}},
      {sent.kind == :object and sent.chosen.provider.wire == :anthropic,
       {:anthropic_structured_output_mode, :json_schema}},
      {sent.kind == :object and sent.chosen.provider.wire != :anthropic,
       {:openai_structured_output_mode, :json_schema}}
    ]
    |> Enum.flat_map(fn
      {true, option} -> [option]
      {false, _option} -> []
    end)
    |> case do
      [] -> []
      options -> [provider_options: options]
    end
  end

  defp searching?(%{
         request: %{tools: tools, tool_search_after: most},
         abilities: %{tool_search: true}
       }),
       do: length(tools) > most

  defp searching?(_sent), do: false

  ## What came back

  defp answered({:ok, %ReqLLM.Response{} = response}, asked, _secret) do
    refused? = refused?(response)
    sent = served(asked, response.provider_meta["iterations"])
    usage = response.usage |> read_usage() |> recorded(sent, refused?)

    case {refused?, thought_only?(response), sent.kind} do
      {true, _thought, _kind} -> {:refused, refusal(sent)}
      {false, true, _kind} -> {:error, thought_only()}
      {false, false, :object} -> object(response, sent, usage)
      {false, false, _kind} -> {:ok, answer(response, sent, usage, nil)}
    end
  end

  defp answered({:streamed, response, replay}, sent, secret) do
    case {answered({:ok, response}, sent, secret), sent.kind} do
      {{:ok, answer}, :turn} -> {:ok, %{answer | replay: replay}}
      {other, _kind} -> other
    end
  end

  # A stream that broke keeps a row of what the provider said it used, and is not asked again once
  # its text reached the page.
  defp answered({:broke, error, chunks}, sent, secret) do
    broken = Map.merge(sent, %{started?: chunks != [], counted?: broken_usage(chunks, sent)})

    case {answered({:error, error}, broken, secret), on_page?(chunks, sent)} do
      {{:failed, sentence}, true} -> {:error, sentence}
      {other, _told} -> other
    end
  end

  defp answered({:error, sentence}, _sent, _secret) when is_binary(sentence),
    do: {:error, sentence}

  # A stream's failure is the provider's answer inside it, so its 429 tries the next key too.
  defp answered(
         {:error, %ReqLLM.Error.API.Stream{cause: %ReqLLM.Error.API.Request{} = cause}},
         sent,
         secret
       ),
       do: answered({:error, cause}, sent, secret)

  defp answered({:error, error}, sent, secret) do
    opts = [
      secret: secret,
      timeout: ModelProvider.limits(sent.chosen.provider)["timeout"] * 1000,
      waited: sent.waited,
      tries: sent.failed + 1,
      started?: Map.get(sent, :started?, false)
    ]

    unheard(error, sent)
    failed(error, sent[:on_failed])

    Said.warn(error, %{
      provider: sent.chosen.provider.slug,
      model: sent.chosen.model.model_id,
      site_id: sent.request.site_id
    })

    case {Said.heard(error, opts), error} do
      {{:snooze, seconds}, %ReqLLM.Error.API.Request{status: 429}} -> {:over_limit, seconds}
      {{:error, sentence}, error} -> ended(sentence, error, sent.request)
      {heard, _error} -> heard
    end
  end

  # The provider may bill a question whose answer never came, and nobody says how much: a trial keeps
  # the row of a cut call for it, so its cost is never said to be nothing (ADR 0073).
  defp unheard(error, %{request: %{trial?: true}} = sent) do
    if Said.unheard?(error) and sent[:counted?] != true, do: cut(sent).(nil)
    :ok
  end

  defp unheard(_error, _live), do: :ok

  defp failed(_error, nil), do: :ok
  defp failed(error, on_failed), do: on_failed.(Said.status(error))

  defp ended(sentence, error, request) do
    cond do
      Said.passing?(error) -> {:failed, sentence}
      Said.turned_down?(error) -> {:error, final(sentence, :turned_down, request)}
      true -> {:error, sentence}
    end
  end

  defp on_page?(chunks, %{on_chunk: on_chunk}) when is_function(on_chunk, 1),
    do: Enum.any?(chunks, &match?(%{type: :content, text: text} when text not in [nil, ""], &1))

  defp on_page?(_chunks, _sent), do: false

  # Whether it kept one.
  defp broken_usage(chunks, sent) do
    case Enum.find_value(chunks, &(&1.metadata || %{})[:usage]) do
      nil ->
        false

      used ->
        used |> read_usage() |> recorded(sent, false, ":try:#{sent.failed + 1}")
        true
    end
  end

  # Keeps the row of a call that was cut, from what the provider had reported of it. The process beside
  # the call is handed no prompt.
  defp cut(sent) do
    sent = %{
      sent
      | request: %{sent.request | system: "", messages: [], context: [], tools: []},
        on_chunk: nil
    }

    fn used ->
      (used || %{})
      |> read_usage()
      |> recorded(Map.put(sent, :cut, true), false, Cut.new_suffix())
    end
  end

  # The attempts of the provider's own fallback (`MishkaAutomation.AI.Call.Wire`): the last one
  # wrote the answer, so the answer, its price and its usage row are that model's; the ones before
  # it refused, and keep one row together.
  defp served(sent, [_first | _more] = attempts) do
    case List.last(attempts) do
      %{"type" => "fallback_message", "model" => served} ->
        attempts
        |> Enum.reject(&(&1["model"] == served))
        |> declined(sent)

        told_fallback(sent.request, sent.chosen, served, :refusal)
        update_in(sent.chosen, &taken_over(&1, served))

      _the_model_itself ->
        sent
    end
  end

  defp served(sent, _none), do: sent

  # Sticky routing: the provider went straight to its fallback, and nothing was refused.
  defp declined([], _sent), do: :ok

  defp declined(attempts, sent) do
    attempts
    |> Enum.map(&read_usage/1)
    |> Enum.reduce(fn one, sum -> Map.merge(one, sum, &added/3) end)
    |> recorded(sent, true, ":declined")

    refusal(sent)
  end

  defp added(_kind, one, sum) when is_integer(one), do: one + sum
  defp added(_kind, one, _sum), do: one

  # The row's own prices are the asked model's, so the one that answered is priced from `llm_db`.
  defp taken_over(%{model: model} = chosen, served),
    do:
      Map.merge(chosen, %{
        model: %{
          model
          | model_id: served,
            price_in: nil,
            price_out: nil,
            price_cache_read: nil,
            price_cache_write: nil
        },
        fell_back: :refusal,
        from: model.model_id
      })

  # An answer cut at `max_tokens` with nothing in it: the model spent every token on its thinking.
  defp thought_only?(%ReqLLM.Response{finish_reason: :length} = response),
    do:
      (ReqLLM.Response.text(response) || "") == "" and ReqLLM.Response.tool_calls(response) == [] and
        response.object in [nil, %{}]

  defp thought_only?(_response), do: false

  defp thought_only,
    do:
      plain(
        "default",
        gettext_noop(
          "The model used all its tokens thinking and gave no answer; raise Longest answer (tokens) or lower the effort."
        ),
        []
      )

  defp refused?(%ReqLLM.Response{finish_reason: :content_filter}), do: true
  defp refused?(response), do: ReqLLM.Response.refusals(response) != []

  defp refusal(%{chosen: %{model: model}, request: request}) do
    :telemetry.execute(@refused, %{count: 1}, %{
      site_id: request.site_id,
      model: model.model_id,
      job: request.job
    })

    plain("default", gettext_noop("The model {$model} refused to answer."), model: model.model_id)
  end

  defp object(response, %{request: %{schema: schema}} = sent, usage)
       when is_map(schema) and not is_struct(schema),
       do: {:ok, answer(response, sent, usage, response.object || %{})}

  defp object(response, sent, usage) do
    case sent.request.schema.builder(response.object || %{}) do
      {:ok, built} ->
        {:ok, answer(response, sent, usage, built)}

      {:error, _errors} ->
        {:error, plain("default", gettext_noop("The model's answer did not fit its shape."), [])}
    end
  end

  defp answer(response, sent, usage, object) do
    {:ok, answer} =
      Answer.builder(%{
        text: ReqLLM.Response.text(response) || "",
        object: object,
        tool_calls: Enum.map(ReqLLM.Response.tool_calls(response), &ReqLLM.ToolCall.to_map/1),
        stop: response.finish_reason,
        usage: usage,
        model: sent.chosen.model.model_id,
        provider: sent.chosen.provider.slug,
        fell_back: fell_back(sent.chosen),
        cache: %{read: usage.cache_read, write: usage.cache_write},
        at: DateTime.utc_now()
      })

    answer
  end

  ## Usage

  defp read_usage(used), do: used |> ReqLLM.Usage.normalize() |> usage()

  defp usage(usage) do
    read = usage[:cache_read_tokens] || usage[:cached_tokens] || 0
    write = usage[:cache_write_tokens] || usage[:cache_creation_tokens] || 0
    input = usage[:input_tokens] || 0

    %{
      tokens_in: if(usage[:input_includes_cached], do: max(input - read - write, 0), else: input),
      tokens_out: usage[:output_tokens] || 0,
      cache_read: read,
      cache_write: write,
      reasoning: usage[:reasoning_tokens] || 0,
      provider_cost: provider_cost(usage[:provider_cost]),
      cost: nil,
      cost_from: :none
    }
  end

  defp provider_cost(%{cost: cost}) when is_number(cost), do: cost
  defp provider_cost(_none), do: nil

  defp recorded(
         usage,
         %{request: request, chosen: chosen, call: call} = sent,
         refused?,
         suffix \\ ""
       ) do
    Limits.spent(request.site_id, chosen.provider, usage.tokens_in + usage.tokens_out)

    %{
      site_id: request.site_id,
      key: usage_key(request, call) <> suffix,
      kind: if(request.trial?, do: :eval, else: :model),
      run_id: request.run_id,
      step_run_id: request.step_run_id,
      turn: request.turn,
      workflow_id: request.workflow_id,
      project_id: request.project_id,
      bot_id: request.bot_id,
      team_id: request.team_id,
      person_id: Subject.person(request),
      groups: GroupCap.keys(request.group_budgets),
      started_by_id: request.actor_id,
      started_by_kind: request.started_by_kind,
      provider: chosen.provider.kind,
      provider_id: chosen.provider.id,
      model: chosen.model.model_id,
      job: request.asked_for || request.job,
      tokens_in: usage.tokens_in,
      tokens_out: usage.tokens_out,
      cache_read: usage.cache_read,
      cache_write: usage.cache_write,
      reasoning: usage.reasoning,
      fell_back: chosen.fell_back != nil,
      refused: refused?,
      cut: Map.get(sent, :cut, false) and not Models.free?(chosen.provider)
    }
    |> Map.merge(cost(usage, sent))
    |> Spend.record()
    |> case do
      {:ok, %{cost: cost, cost_from: cost_from}} ->
        %{usage | cost: Spend.known(cost, cost_from), cost_from: cost_from}

      {:ok, :duplicate} ->
        usage

      {:error, _error} ->
        Logger.warning(
          "A model call's usage row was not kept: site #{request.site_id}, model #{chosen.model.model_id}, #{sent.kind}"
        )

        usage
    end
  end

  defp usage_key(%{run_id: run_id, step_id: step_id} = request, call)
       when is_binary(run_id) and is_binary(step_id),
       do:
         Spend.key(
           request.scope || run_id,
           step_id,
           request.visit,
           request.attempt,
           request.turn,
           call
         )

  defp usage_key(_request, _call), do: "call:" <> Ecto.UUID.generate()

  defp cost(%{provider_cost: cost}, _sent) when is_number(cost),
    do: %{cost: cost, cost_from: :provider}

  # A model row with no price of its own is priced by `Spend.record/1` from `llm_db`; one on a
  # server the site runs costs nothing.
  defp cost(_usage, %{
         chosen: %{
           model: %{
             price_in: nil,
             price_out: nil,
             price_cache_read: nil,
             price_cache_write: nil
           },
           provider: provider
         }
       }) do
    case Models.free?(provider) do
      true -> %{cost: 0, cost_from: :price_list}
      false -> %{}
    end
  end

  # A kind of token used with no price anywhere counts 0 and marks the row `:partial`, as
  # `Spend.record/1` marks one it prices from `llm_db`. A read from the cache costs no more than
  # the token would, so it falls back to the row's price in; a write may cost more, so it does not.
  defp cost(usage, %{chosen: %{model: model}, spec: spec}) do
    %{cost: listed} = Spend.listing(spec)

    {sum, cost_from} =
      Enum.reduce(
        [
          {usage.tokens_in, model.price_in || listed[:input]},
          {usage.tokens_out, model.price_out || listed[:output]},
          {usage.cache_read, model.price_cache_read || listed[:cache_read] || model.price_in},
          {usage.cache_write, model.price_cache_write || listed[:cache_write]}
        ],
        {Decimal.new(0), :price_list},
        fn
          {0, _price}, acc ->
            acc

          {_tokens, nil}, {sum, _from} ->
            {sum, :partial}

          {tokens, price}, {sum, from} ->
            {tokens |> Decimal.new() |> Decimal.mult(price) |> Decimal.add(sum), from}
        end
      )

    %{cost: Decimal.div(sum, @million), cost_from: cost_from}
  end

  ## Telemetry

  defp timed({:ok, %Answer{} = answer}, began),
    do: {:ok, %{answer | ms: System.monotonic_time(:millisecond) - began}}

  defp timed(result, _began), do: result

  defp measured({:ok, %Answer{usage: usage}}),
    do: %{tokens_in: usage.tokens_in, tokens_out: usage.tokens_out, cost: usage.cost || 0.0}

  defp measured(_result), do: %{tokens_in: 0, tokens_out: 0, cost: 0.0}

  defp outcome({:ok, %Answer{model: model}}), do: %{outcome: :answered, model: model}
  defp outcome({:refused, _sentence}), do: %{outcome: :refused}
  defp outcome({:snooze, _seconds}), do: %{outcome: :snoozed}
  defp outcome({:held, _hold}), do: %{outcome: :held}
  defp outcome({:error, _sentence}), do: %{outcome: :failed}
end
