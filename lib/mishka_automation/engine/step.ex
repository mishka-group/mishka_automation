# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Step do
  @moduledoc """
  The one Jido Action a piece runs (ADR 0004): it builds the step's settings from their stored
  data with the step type's own settings module, and calls the step type's `run/2` with
  `%{settings:, input:}` and the context the engine hands it (`given/2`): `:run_id`, `:step_id`,
  `:visit`, `:key`, the step's run row (`:step_run_id`, nil outside a run), the run's site
  (`:site_id`), the person who started the run (`:actor`, nil for a run nobody started) and how
  the run started (`:started_by_kind`: `:person`, `:schedule`, …), where a write of the step comes from (`:origin`,
  `MishkaAutomation.Engine.Origin`), the level the step runs at (`:level`, 1 to 4, the run's or the
  step's own lower one; nil in a sandbox run), which a step that gates its own calls reads (an
  agent's tools), the piece's own Durable id (`:piece_id`: a job that runs again keeps it, a piece
  woken by a wait has a new one), `:sent_back` in a round a loop or a person's "ask for changes" sent
  it back for (`sent_back/2`), and `:resume` after a wait. Any other key with no value is left
  out, so a step that never waited sees no `:resume`.

  The Durable record keeps only the person's id (`:actor_id`); the user itself is the one the job
  lent for this execution (`MishkaAutomation.Engine.Actor.lend/3`), taken back here with no query.
  When the run names a person and no job lent them (they are gone), the step fails with a
  sentence that says so, and is not tried again: it never acts as nobody instead.

  A step a person let run on a card that said what it does (`:let`, the card's mark, #310) runs only
  while it still does that: its step type's `card/2` is asked again here, inside the piece, with the
  settings the plugins before the step left. When the marks differ the step type is not called, and
  the piece answers what it would do now (`asks_again`), for a new card.

  An item of a chunk a step plugin stopped (`:stop` in the context, the plugin's sentence) fails
  with that sentence and the step type is not called (`MishkaAutomation.Engine.Chunks`).

  A step that must not repeat (`MishkaAutomation.StepType.repeat/2` is `:unsafe`) is written down
  just before its step type is called (`MishkaAutomation.StepRun`, `:called`). A server that stops
  after that leaves the piece without an answer, and Jido runs it again when the run goes on: the
  step then finds that it was called, calls nothing, and fails with a sentence that says so, which no
  retry follows. One write, for such a step only.

  For a run marked as ended (`MishkaAutomation.Engine.Actor.ended/2`) nothing is called: the piece of
  a run that ended while it worked is only finished, to be deleted.

  In a sandbox run (`:sandbox` in the context) `MishkaAutomation.Engine.Sandbox` answers first:
  a step with an outside effect, or one that asks a person, is written down instead of run, and a
  step the run gave a stand-in for (`:stand_in`) answers it.

  Every piece runs this same Action, and the step type is called by name, so the piece's Flow and
  its fingerprint do not change when a step type's code does: a deploy strands nothing but a step
  in flight, which the host tries again.
  """

  use Jido.Action, name: "automation_step", schema: Jido.Joi.map()
  alias MishkaAutomation.{Plugins, StepRun, StepType}
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.{Actor, Origin, Sandbox}
  alias MishkaAutomation.Guard.Clean
  alias MishkaAutomation.Knowledge.StepNotes
  alias MishkaAutomation.Tools.Handed

  @impl true
  def run(params, _context) do
    context = context(params)

    case Actor.ended?(context[:run_id]) do
      false -> run_step(context, params)
      true -> {:error, %{message: gettext("The run had ended."), retryable: false}}
    end
  end

  defp run_step(%{stop: stop}, _params) when is_binary(stop), do: {:error, stop}

  defp run_step(context, %{type: type} = params) do
    with {:ok, module} <- step_type(Plugins.fetch(:step_types, type), type),
         {:ok, settings} <- settings(Plugins.values(module).settings, Map.get(params, :settings)) do
      input = params |> Map.get(:data) |> Kernel.||(%{}) |> for_model(Plugins.values(module).kind)
      context = with_sent_back(context, input)

      case Sandbox.instead(module, settings, context |> tried() |> Map.put(:data, input)) do
        :run ->
          module
          |> run_as(%{settings: settings, input: input}, once(context, params))
          |> with_notes(settings)

        recorded ->
          recorded
      end
    end
  end

  # A note it was given may hold words from outside, and then so does what it answers.
  defp with_notes({:ok, %{output: _answer} = done} = answered, settings) do
    case StepNotes.from_outside?(settings) do
      true -> {:ok, Map.put(done, :from_outside, true)}
      false -> answered
    end
  end

  defp with_notes(answered, _settings), do: answered

  # A model and an agent get what people outside wrote as a reader of it sees it.
  defp for_model(data, kind) when kind in [:ai, :agent], do: Clean.given(data)
  defp for_model(data, _asks_none), do: data

  # A chunk and a run in memory have no row of the step's own to write on; neither holds such a step
  # to its one call (`MishkaAutomation.Engine.Chunks` takes none).
  defp once(%{step_run_id: _row} = context, %{type: type} = params) do
    step = %{"type" => type, "settings" => Map.get(params, :settings)}

    case StepType.repeat(step, context[:site_id]) do
      :unsafe -> Map.put(context, :call_once, true)
      _harmless_or_keyed -> context
    end
  end

  defp once(context, _params), do: context

  # The step of a trial asks its action as the person the run acts for (`dry_check/2`).
  defp tried(%{trial: id} = context) when is_binary(id) do
    case actor(context) do
      {:ok, actor} -> given(context, actor)
      :error -> context
    end
  end

  defp tried(context), do: context

  defp with_sent_back(context, data) do
    case sent_back(context[:step_id], data) do
      nil -> context
      back -> Map.put(context, :sent_back, back)
    end
  end

  @doc """
  Why the step `id` runs once more, read from the run's `data` (#12): the step that sent the run back
  to it (`:from`, `:name`), what that one ended on and said (`:outcome`, `:said`, its output: a
  check's findings, a person's note), and what this step answered the round before (`:before`). nil
  in a round nothing sent back.

      iex> steps = %{"check" => %{"outcome" => "failed", "output" => "Too long."}, "write" => %{"output" => "Hi"}}
      iex> data = %{"back" => %{"write" => %{"from" => "check", "name" => "Check"}}, "steps" => steps}
      iex> MishkaAutomation.Engine.Step.sent_back("write", data)
      %{from: "check", name: "Check", outcome: "failed", said: "Too long.", before: "Hi"}
      iex> MishkaAutomation.Engine.Step.sent_back("check", data)
      nil
  """
  @spec sent_back(String.t() | nil, map() | nil) :: map() | nil
  def sent_back(id, %{"back" => back} = data) when is_map_key(back, id),
    do: sent_back(back[id], id, data)

  def sent_back(_id, _data), do: nil

  # The step's own checks found something (`MishkaAutomation.Engine.StepChecks`).
  defp sent_back(%{"found" => found, "name" => name}, id, data) do
    %{
      from: "checks",
      name: name,
      outcome: "checks",
      said: %{"found" => found},
      before: get_in(data, ["steps", id, "output"])
    }
  end

  defp sent_back(%{"from" => from, "name" => name}, id, data) do
    said = get_in(data, ["steps", from]) || %{}

    %{
      from: from,
      name: name,
      outcome: said["outcome"],
      said: said["output"],
      before: get_in(data, ["steps", id, "output"])
    }
  end

  defp run_as(module, params, context) do
    case actor(context) do
      {:ok, actor} ->
        as_let(module, params, given(context, actor))

      :error ->
        {:error,
         %{message: gettext("The person who started this run is gone."), retryable: false}}
    end
  end

  defp as_let(module, %{settings: settings, input: input} = params, %{let: mark} = context) do
    case StepType.card(module, settings, Map.put(context, :data, input)) do
      %{handed: ^mark} -> call(module, params, context)
      other -> asks_again(other || %{}, mark)
    end
  end

  defp as_let(module, params, context), do: call(module, params, context)

  defp call(module, params, %{call_once: true} = context) do
    context = Map.delete(context, :call_once)

    case first_call?(context) do
      true -> module.run(params, context)
      false -> {:error, %{message: cut_off(), retryable: false}}
    end
  end

  defp call(module, params, context), do: module.run(params, context)

  defp first_call?(%{step_run_id: id, piece_id: piece, site_id: site_id}) do
    StepRun
    |> Ash.Query.filter(id == ^id)
    |> Ash.bulk_update!(:called, %{piece: piece},
      strategy: [:atomic],
      return_records?: true,
      select: [:id],
      tenant: site_id,
      authorize?: false
    )
    |> Map.fetch!(:records)
    |> Enum.any?()
  end

  defp cut_off do
    gettext(
      "The server stopped in the middle of this step. Its work may be done, and a repeat could do it twice, so it was not called again."
    )
  end

  defp asks_again(card, mark) do
    changed = Handed.changed(mark, card)
    body = [changed, card[:body]] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("\n\n")

    {:ok,
     %{
       wait: %{asks_again: Map.put(card, :body, body)},
       log: [%{level: "warn", message: changed}]
     }}
  end

  @doc """
  What the step of `params` (`MishkaAutomation.Engine.Piece.params/1`) says on the card a person
  lets it run on, acting as `actor` (`MishkaAutomation.StepType.card/3`), or nil when its type says
  nothing, is not installed, or its settings do not build.
  """
  @spec card(map(), struct() | nil) :: map() | nil
  def card(params, actor), do: said(params, actor, &StepType.card/3)

  @doc """
  What the step of `params` would change, acting as `actor`, for the card of an approval before it
  (`MishkaAutomation.StepType.covered/3`), or nil when it changes nothing or cannot tell.
  """
  @spec covered(map(), struct() | nil) :: map() | nil
  def covered(params, actor), do: said(params, actor, &StepType.covered/3)

  defp said(%{type: type, settings: stored, data: data} = params, actor, says) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         {:ok, settings} <- settings(Plugins.values(module).settings, stored) do
      says.(module, settings, params |> context() |> given(actor) |> Map.put(:data, data))
    else
      _nothing_to_say -> nil
    end
  end

  @doc """
  Why `step`, as its run keeps it, cannot run whoever lets it (`MishkaAutomation.StepType.cannot/3`),
  or nil: then a person may be asked. `context` is its `:site_id`, the person it acts as (`:actor`)
  and the run's `:data`.
  """
  @spec cannot(map(), %{site_id: String.t(), actor: struct() | nil, data: map()}) ::
          String.t() | nil
  def cannot(%{"type" => type} = step, context) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         {:ok, settings} <- settings(Plugins.values(module).settings, step["settings"]) do
      StepType.cannot(module, settings, context)
    else
      _its_run_says_why -> nil
    end
  end

  defp actor(%{actor_id: id, run_id: run_id}) when is_binary(id), do: Actor.lent(run_id, id)
  defp actor(_context), do: {:ok, nil}

  @doc """
  The context a step type's `run/2` is handed, from the one its piece keeps and the person the
  run acts as: every key the piece keeps, `:site_id` (nil only outside a run) and `:actor` always
  there, and no `:actor_id`. The person is marked as one a run acts for
  (`MishkaAutomation.Engine.Origin.acting/2`), so nothing the step reads as them is theirs alone.
  """
  @spec given(map(), struct() | nil) :: map()
  def given(context, actor) do
    context
    |> Map.delete(:actor_id)
    |> Map.put_new(:site_id, nil)
    |> Map.put(:actor, Origin.acting(actor, context[:origin]))
  end

  defp step_type({:ok, module}, _type), do: {:ok, module}

  defp step_type(:error, type),
    do: {:error, plain("default", gettext_noop("There is no step type {$type}."), type: type)}

  defp settings(nil, _stored), do: {:ok, nil}

  defp settings(module, stored) do
    case module.builder(stored || %{}) do
      {:ok, settings} -> {:ok, settings}
      {:error, _errors} -> {:error, gettext("The step's settings no longer build.")}
    end
  end

  defp context(params) do
    for {key, value} <- Map.get(params, :context) || %{}, not is_nil(value), into: %{} do
      {context_key(key), value}
    end
  end

  defp context_key(key)
       when key in [
              :run_id,
              :step_id,
              :scope,
              :visit,
              :attempt,
              :key,
              :resume,
              :let,
              :yes,
              :checkpoint,
              :now,
              :sandbox,
              :trial,
              :stand_in,
              :stop,
              :site_id,
              :actor_id,
              :step_run_id,
              :started_by_kind,
              :trigger_id,
              :level,
              :visitor,
              :looked,
              :group_budgets,
              :piece_id
            ],
       do: key

  defp context_key(:origin), do: :origin
  defp context_key("origin"), do: :origin

  defp context_key("sandbox"), do: :sandbox
  defp context_key("trial"), do: :trial
  defp context_key("stand_in"), do: :stand_in
  defp context_key("stop"), do: :stop
  defp context_key("site_id"), do: :site_id
  defp context_key("actor_id"), do: :actor_id
  defp context_key("step_run_id"), do: :step_run_id
  defp context_key("started_by_kind"), do: :started_by_kind
  defp context_key("trigger_id"), do: :trigger_id
  defp context_key("level"), do: :level
  defp context_key("visitor"), do: :visitor
  defp context_key("looked"), do: :looked
  defp context_key("group_budgets"), do: :group_budgets
  defp context_key("piece_id"), do: :piece_id

  defp context_key("checkpoint"), do: :checkpoint
  defp context_key("let"), do: :let
  defp context_key("yes"), do: :yes
  defp context_key("run_id"), do: :run_id
  defp context_key("step_id"), do: :step_id
  defp context_key("scope"), do: :scope
  defp context_key("visit"), do: :visit
  defp context_key("attempt"), do: :attempt
  defp context_key("key"), do: :key
  defp context_key("resume"), do: :resume
  defp context_key(key), do: key
end
