# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Piece do
  @moduledoc """
  Runs one piece of a run with `Jido.Durable` (ADR 0004). A piece is one step today: one
  execution under the id `run:step:visit:attempt` (`:resume` added after a wait), running
  `MishkaAutomation.Engine.Step`. Starting the same piece again returns its saved result instead
  of running the step twice, so the host may always start a piece again after a crash.

  A step whose type is harmless to repeat (`repeat: :harmless`, `MishkaAutomation.StepType`)
  changes nothing outside its run, and one whose effects are ours (`repeat: :ours`) only answers
  them as rows written once by key, so a saved answer protects nothing: it runs the same Action
  with Jido's immediate executor (`Jido.Exec.run/4`), in a task of
  `MishkaAutomation.Engine.Steps` with the piece's timeout, and writes no Durable record (no
  query; about 100 for a Durable piece). Its answers are the same as the Durable path's, a time
  limit and a killed task included (`failed`, tried again). Started again after a crash, it runs
  again.

  A retry is a new attempt, with its own id, that the host schedules with the step's backoff;
  Jido makes one attempt per execution.

  The piece names its run's site (`:site_id`) and the person who started the run (`:actor_id`),
  which the Durable record keeps, and carries that person loaded (`:actor`), which it lends to the
  step for the length of the execution (`MishkaAutomation.Engine.Actor.lend/3`), so the user
  never goes into the record and the step reads no row to find them
  (`MishkaAutomation.Engine.Step`).

  ## What it answers

    * `{:done, %{outcome:, output:, recorded:, log:, receipt_id:}}`: the step finished; `recorded`
      when the sandbox only wrote down what it would have done (`MishkaAutomation.Engine.Sandbox`);
      `log` the lines the step asked to write in its log (`[]` when none); `receipt_id` the receipt
      the CMS kept of the tool it called (#341), nil for none.
    * `{:wait, wait}`: the step asks to wait (`%{until: …}`, `%{decision: …}`, or `%{budget: hold}`
      for room in a budget: its `:id`, the `:amount` its call may cost and what it `:said`), or
      `%{outside: …}` for an answer from outside the run (`MishkaAutomation.Engine.Outside`).
    * `{:wait, %{asks_again: card}}`: a person let the step run on a card, and it would now do
      something else (`MishkaAutomation.Engine.Step`): it did nothing, and `card` is what it would do.
    * `{:failed, message}`: the step failed; the host retries it or follows `error`.
    * `{:final, message}`: the step failed and said another try would fail the same way
      (`Jido.Error.retryable?/1` is false: a step type's `{:error, %{message: …, retryable: false}}`,
      or a Jido error that is never retried, such as a validation error); the host follows
      `error` at once. A step whose tool failed and left a receipt answers
      `%{message: message, receipt_id: id}` in its place (`:failed` too), and one whose call was
      stopped before it was sent `%{message: message, call_stopped_by: map}`.
    * `{:continue, checkpoint}`: the step did a part of its work and asks to be called again
      with `checkpoint` (ADR 0006); each call is its own Durable execution, `…:s<n>`.
    * a wait or a checkpoint may hold `log_lines`, the lines the step handed with it (`log:` beside
      `wait:` or `continue:`), which the host writes before it goes on and never keeps in either.
    * `{:uncertain, message}`: Jido cannot tell whether the step's effect happened (its process
      was killed); the host tries it again, since every step with an outside effect sends its key.

  ## Another job holds the piece

  Jido.Durable lets one operation at a time run an execution and answers any other
  `{:error, :execution_busy}`. That is not the step's failure: another job of the same run or
  branch is running this piece. `run/1` raises `MishkaAutomation.Engine.Piece.Busy`, so this job
  writes no failure over the other's step run and Oban tries it again later, when the piece's saved
  answer is there. One `:advance` job per record keeps this rare
  (`MishkaAutomation.Resources.Changes.EnqueueAdvance.one_job/0`).

  ## Telemetry

  `[:mishka_cms, :automation_piece, :start | :stop | :exception]` around each piece, with
  `:run_id`, `:step_id`, `:type`, `:visit` and `:attempt` (never its settings or data); `:stop`
  adds `:answer`: `:done`, `:wait`, `:failed`, `:final` or `:uncertain`, and `:durable`: whether
  the piece ran as a Durable execution.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias Jido.Durable

  defmodule Busy do
    @moduledoc "Another job runs this piece now (Jido.Durable's `:execution_busy`)."
    defexception [:id]

    @impl true
    def message(%{id: id}), do: "Another job runs the piece #{id} now; this job tries later."
  end

  alias Jido.Flow.Ref
  alias MishkaAutomation.{Engine, Plugins, StepType}
  alias MishkaAutomation.Engine.Errors
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Hub.Error.Raised

  @steps MishkaAutomation.Engine.Steps
  @source "/mishka/automation"

  @flow Jido.Flow.new!(%{
          name: "automation_piece",
          components: [
            %{
              kind: :step,
              name: "step",
              action: MishkaAutomation.Engine.Step,
              params: %{
                type: Ref.input(:type),
                settings: Ref.input(:settings),
                data: Ref.input(:data),
                context: Ref.input(:context)
              }
            }
          ],
          output: Ref.result("step")
        })

  @typedoc "What the host hands a piece."
  @type piece :: %{
          required(:run_id) => String.t(),
          optional(:scope) => String.t(),
          optional(:site_id) => String.t(),
          optional(:actor_id) => String.t() | nil,
          optional(:actor) => struct() | nil,
          optional(:step_run_id) => String.t(),
          optional(:started_by_kind) => atom(),
          optional(:level) => 1..4 | nil,
          optional(:piece_id) => String.t(),
          required(:step) => map(),
          required(:visit) => pos_integer(),
          required(:attempt) => pos_integer(),
          optional(:data) => map(),
          optional(:resume) => map() | nil,
          optional(:slice) => non_neg_integer(),
          optional(:checkpoint) => map() | nil,
          optional(:ran_ms) => integer(),
          optional(:timeout_ms) => pos_integer(),
          optional(:sandbox) => boolean(),
          optional(:trial) => String.t() | nil,
          optional(:stand_in) => map() | nil,
          optional(:let) => String.t() | nil,
          optional(:reply) => %{optional(String.t()) => String.t()} | nil,
          optional(:yes) => String.t() | nil,
          optional(:set) => map(),
          optional(:input) => map(),
          optional(:origin) => MishkaAutomation.Engine.Origin.t() | nil,
          optional(:touched) => [MishkaAutomation.Guard.Words.mark()],
          optional(:held) => [MishkaAutomation.Guard.Words.mark()],
          optional(:visitor) => boolean(),
          optional(:log) => list(),
          optional(:effects) => list(),
          optional(:receipt_id) => String.t() | nil,
          optional(:told) => Words.told()
        }

  @typedoc "Why a step's tool failed, and the receipt the CMS kept of it."
  @type failed_tool ::
          %{message: String.t(), receipt_id: String.t()}
          | %{message: String.t(), call_stopped_by: MishkaAutomation.Spend.Gate.call_stopped_by()}

  @typedoc "What a piece answers."
  @type answer ::
          {:done, map()}
          | {:wait, map()}
          | {:continue, map()}
          | {:failed, String.t() | failed_tool()}
          | {:final, String.t() | failed_tool()}
          | {:uncertain, String.t()}

  @doc "The stable key of a step at a visit, the one a step with an outside effect sends."
  @spec key(String.t(), String.t(), pos_integer()) :: String.t()
  def key(run_id, step_id, visit), do: "#{run_id}:#{step_id}:#{visit}"

  @doc "The Jido execution id of a piece."
  @spec execution_id(piece()) :: String.t()
  def execution_id(%{step: %{"id" => step_id}, visit: visit, attempt: attempt} = piece),
    do: "#{key(scope(piece), step_id, visit)}:#{attempt}#{resumed(piece)}"

  @doc """
  What a piece's ids and stable key start with: its run's id, or a branch's scope
  (`<run>:g<gate visit>:<branch key>`), so two items of a group never share a key.
  """
  @spec scope(piece()) :: String.t()
  def scope(%{scope: scope}) when is_binary(scope), do: scope
  def scope(%{run_id: run_id}), do: run_id

  @doc "The Durable execution of one call of a piece: its id, and `:s<n>` for a checkpointed call."
  @spec durable_id(piece()) :: String.t()
  def durable_id(%{slice: slice} = piece) when is_integer(slice) and slice > 0,
    do: "#{execution_id(piece)}:s#{slice}"

  def durable_id(piece), do: execution_id(piece)

  @doc """
  The Durable execution that waited before the piece `durable_id` woke: a step that keeps what it
  paid for reads it there (`MishkaAutomation.Engine.Walk` runs a woken piece under `:resume`, and one
  that waits again under the next slice of it). nil for a piece no wait woke.

      iex> MishkaAutomation.Engine.Piece.before("run:ask:1:1:resume")
      "run:ask:1:1"
      iex> MishkaAutomation.Engine.Piece.before("run:ask:1:1:resume:s1")
      "run:ask:1:1:resume"
      iex> MishkaAutomation.Engine.Piece.before("run:ask:1:1:resume:s2")
      "run:ask:1:1:resume:s1"
      iex> MishkaAutomation.Engine.Piece.before("run:ask:1:1")
      nil
  """
  @spec before(String.t()) :: String.t() | nil
  def before(durable_id) do
    case Regex.run(~r/\A(.+):resume(?::s(\d+))?\z/, durable_id, capture: :all_but_first) do
      [first] -> first
      [first, "1"] -> first <> ":resume"
      [first, slice] -> "#{first}:resume:s#{String.to_integer(slice) - 1}"
      nil -> nil
    end
  end

  defp resumed(%{resume: resume}) when is_map(resume), do: ":resume"
  defp resumed(_piece), do: ""

  @doc "Runs the piece, or reads its saved answer when it already ran."
  @spec run(piece()) :: answer()
  def run(piece) do
    metadata = %{
      run_id: piece.run_id,
      step_id: piece.step["id"],
      type: piece.step["type"],
      visit: piece.visit,
      attempt: piece.attempt
    }

    durable? = durable?(piece.step)

    :telemetry.span([:mishka_cms, :automation_piece], metadata, fn ->
      answer =
        Engine.Actor.lend(piece.run_id, Map.get(piece, :actor), fn ->
          execute(piece, durable?)
        end)

      {answer, Map.merge(metadata, %{answer: elem(answer, 0), durable: durable?})}
    end)
  end

  @doc """
  Whether a piece of `step` runs as a Durable execution: every step but one whose type is
  harmless to repeat (`MishkaAutomation.StepType.harmless?/1`) or whose effects are ours
  (`repeat: :ours`: it answers them as rows the engine writes once, `MishkaAutomation.Effect`,
  and acts on nothing itself); a type that is gone counts as Durable.
  """
  @spec durable?(map()) :: boolean()
  def durable?(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> not (StepType.harmless?(module) or Plugins.values(module).repeat == :ours)
      :error -> true
    end
  end

  defp execute(piece, true) do
    id = durable_id(piece)

    with :ok <- Engine.ensure_started() do
      Engine.instance()
      |> Durable.start(@flow, signal(piece, id), id: id, exec_opts: exec_opts(piece))
      |> answer(id)
    end
  end

  defp execute(piece, false) do
    Engine.Step
    |> Jido.Exec.run(params(piece), %{}, [{:task_supervisor, @steps} | exec_opts(piece)])
    |> step_answer()
  end

  defp signal(piece, id),
    do: Jido.Signal.new!("mishka.automation.piece", params(piece), source: @source, id: id)

  @doc "What the piece hands `MishkaAutomation.Engine.Step`: its type, settings, data and context."
  @spec params(piece()) :: map()
  def params(%{run_id: run_id, step: step, visit: visit, data: data} = piece) do
    step_id = step["id"]

    %{
      type: step["type"],
      settings: step["settings"],
      data: data,
      context: %{
        run_id: run_id,
        site_id: Map.get(piece, :site_id),
        actor_id: Map.get(piece, :actor_id),
        origin: Map.get(piece, :origin),
        step_id: step_id,
        checks: step["checks"] || [],
        scope: scope(piece),
        visit: visit,
        attempt: piece.attempt,
        key: key(scope(piece), step_id, visit),
        step_run_id: Map.get(piece, :step_run_id),
        started_by_kind: Map.get(piece, :started_by_kind),
        level: Map.get(piece, :level),
        visitor: if(Map.get(piece, :visitor), do: true),
        looked: if(Map.get(piece, :held, []) != [], do: true),
        group_budgets: step["group_budgets"],
        piece_id: durable_id(piece),
        resume: Map.get(piece, :resume),
        let: Map.get(piece, :let),
        yes: Map.get(piece, :yes),
        checkpoint: Map.get(piece, :checkpoint),
        sandbox: sandbox(piece),
        trial: Map.get(piece, :trial),
        stand_in: Map.get(piece, :stand_in),
        reply: Map.get(piece, :reply)
      }
    }
  end

  defp sandbox(%{sandbox: true}), do: true
  defp sandbox(_piece), do: nil

  defp exec_opts(piece), do: [max_attempts: 1, timeout: Map.get(piece, :timeout_ms, 300_000)]

  defp answer({:ok, %{state: :completed}}, id), do: id |> result() |> step_answer()
  defp answer({:ok, %{state: :failed}}, id), do: id |> result() |> failed()
  defp answer({:ok, %{state: :uncertain}}, id), do: {:uncertain, id |> result() |> failure()}

  defp answer({:ok, %{state: state}}, _id),
    do:
      {:uncertain, plain("default", gettext_noop("The step stopped as {$state}."), state: state)}

  defp answer({:error, :execution_busy}, id), do: raise(Busy, id: id)
  defp answer({:error, reason}, _id), do: {:failed, message(reason)}

  defp result(id) do
    {:ok, ref} = Durable.ref(Engine.instance(), id)
    Durable.result(Engine.instance(), ref)
  end

  defp step_answer({:ok, %{outcome: outcome, output: output} = done}),
    do:
      {:done,
       %{
         outcome: outcome,
         output: output,
         recorded: Map.get(done, :recorded, false),
         log: Map.get(done, :log, []),
         effects: Map.get(done, :effects, []),
         receipt_id: Map.get(done, :receipt_id)
       }
       |> Map.merge(Words.told(done))}

  defp step_answer({:ok, %{wait: wait} = answer}), do: {:wait, with_lines(wait, answer)}

  defp step_answer({:ok, %{continue: checkpoint} = answer}),
    do: {:continue, with_lines(checkpoint, answer)}

  defp step_answer({:ok, _other}),
    do: {:failed, gettext("The step answered nothing the engine knows.")}

  defp step_answer({:error, _reason} = failed), do: failed(failed)

  defp with_lines(asked, %{log: [_one | _more] = lines}), do: Map.put(asked, :log_lines, lines)
  defp with_lines(asked, _answer), do: asked

  defp failed({:error, reason}) do
    case Jido.Error.retryable?(reason) do
      true -> {:failed, with_more(message(reason), reason)}
      false -> {:final, with_more(message(reason), reason)}
    end
  end

  defp failed(_result), do: {:failed, gettext("The step failed.")}

  defp with_more(message, %{details: %{reason: %{receipt_id: id}}}) when is_binary(id),
    do: %{message: message, receipt_id: id}

  defp with_more(message, %{details: %{reason: %{call_stopped_by: %{} = by}}}),
    do: %{message: message, call_stopped_by: by}

  defp with_more(message, _reason), do: message

  defp failure({:error, reason}), do: message(reason)
  defp failure(_result), do: gettext("The step failed.")

  @doc """
  The sentence a person reads for a step's failure `reason`, the one way it becomes the step's
  error: a sentence, or the `message` of what the step answered, as it is, and an error of the code
  (an Ash error, an exception, raised in the step or answered by it) as
  `MishkaAutomation.Hub.Error.Raised` says it, the log named for what is not a person's to read.
  """
  @spec message(term()) :: String.t()
  def message(%{details: %{exception: _module}} = raised), do: Raised.sentence(raised, "a step")

  def message(%{details: %{reason: reason}}) when is_map(reason) or is_binary(reason),
    do: message(reason)

  def message(%module{} = error) when is_exception(error) do
    case Module.split(module) do
      ["Jido" | _own] -> Errors.readable(Exception.message(error))
      _code -> Raised.sentence(error, "a step")
    end
  end

  def message(%{message: message}) when is_binary(message), do: Errors.readable(message)
  def message(message) when is_binary(message), do: Errors.readable(message)
  def message(reason) when is_atom(reason), do: inspect(reason)

  def message(_reason) do
    Logger.warning("[mishka_automation] a step failed with a reason that is no sentence")
    gettext("The step failed.")
  end
end
