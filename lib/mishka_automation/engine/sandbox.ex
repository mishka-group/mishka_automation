# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Sandbox do
  @moduledoc """
  The sandbox lane (#56, #57): a run started in the sandbox changes nothing and reaches nothing
  outside: it only writes such a step down. A web request that only reads reaches another server too,
  so it goes out only when the author picks "Run it for real" for its step
  (`mode: "run"`, below). `MishkaAutomation.Engine.Step` asks `instead/3` before it calls a step
  type, for every piece and every item of a chunk, so no lane of the engine reaches past it.

    * A step whose type's `effect` is not `:none` (it changes something, here or elsewhere) is not
      run. It answers its first outcome, and its output says what it would have sent:
      `%{"recorded" => true, "would" => preview}`, the preview from the step type's optional
      `c:MishkaAutomation.StepType.preview/2`, else its settings with no secret, merged into the
      type's `c:MishkaAutomation.StepType.sample/2` when it has one (with `"sample" => true`), so
      the steps after it read fields like a real run's. Its step run is marked `recorded`.
    * A step an agent outside does (`kind: :agent`) is written down in the same way, whatever its
      effect: a try waits for no agent.
    * A step that asks a person (`kind: :human`) does not open a card: the sandbox answers it at
      once with its first outcome (an approval is approved), and its output says so. When the try
      asked for it ("Answer people's steps: Ask me", the stand-in `%{"mode" => "ask"}`,
      `MishkaAutomation.Resources.Changes.StartRun`), it runs as in a real run instead, and its
      card names only the person who started the try (`MishkaAutomation.StepType.Human.decision/4`),
      who alone sees and answers it; the run waits for that answer.
    * Everything else runs as in a real run: a condition, a delay, a fan-out, a read of
      this site's own data whose type has no effect.
    * A step given a stand-in answers that outcome and output before any of the above, for a read
      too, for each item of a fan-out and for a person's step: the sandbox tries the path a real
      answer would take. Its step run is marked `recorded`, and its output carries
      `"stand_in" => true`. The outcome `"error"` fails the step at once, with the output's
      `"message"` or a sentence of its own, with no retry (`retryable: false`, as a step type
      says it): the run takes the step's error path.
    * A step that names a connection its site does not have yet is answered in the same way, and a
      line of the run's log says so, and whether its answer is a sample. Only a real run needs it.
      The stand-in is the run's own (`MishkaAutomation.Run`'s `stand_ins`, from Run now), else the
      step's answer picked in the Builder (`MishkaAutomation.Workflow.Step.Sandbox`, mode
      `"answer"`), as `MishkaAutomation.Engine.Walk.stand_in/2` reads them.
    * A step whose author picked "Run it for real" (mode `"run"`) runs as in a real run, with
      `sandbox: true` in its context so it goes to its own test place; only a type with
      `sandbox_runs`, or one with no effect that asks no person, may be picked so
      (`check_choice/2`).

    * A step that only reads and that words from outside hold (`held/3`, `MishkaAutomation.Guard.Floor`) is written
      down: nobody is asked in a sandbox.

  A trial of an eval suite (`MishkaAutomation.Engine.Trial`, `:trial` in the context) is a sandbox run
  too: the engine picks what answers each step of it, a step that only reads runs (mode `"read"`),
  and beside `"would"` a step with an effect says whether its action would take it
  (`"dry_check"`, `MishkaAutomation.StepType.DryCheck`).

  `MishkaAutomation.Engine.Sandbox.Ready` says, before a try, what the author should set up.

  ## Telemetry

  `[:mishka_cms, :automation_sandbox, :recorded]` for each step the sandbox wrote down instead of
  running, with `:run_id`, `:step_id`, `:type` and `:why` (`:effect` or `:person`).
  `[:mishka_cms, :automation_sandbox, :stand_in]` for each step answered by its stand-in, with
  `:run_id`, `:step_id`, `:type` and `:outcome`.
  `[:mishka_cms, :automation_sandbox, :real]` for each step with an effect that ran for real
  because its author asked, with `:run_id`, `:step_id` and `:type`.
  `[:mishka_cms, :automation_sandbox, :asked]` for each step that asks a person whose card a try
  opened for the person who started it, with `:run_id`, `:step_id` and `:type`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.StepType.DryCheck

  @doc """
  What a step of `module` answers in place of running, given its built `settings` and the
  piece's context (with the step's run data as `:data`, for a preview that fills from it); `:run`
  when it runs for real (not a sandbox run, or a step with no effect).
  """
  @spec instead(module(), struct() | nil, map()) :: :run | {:ok, map()} | {:error, map()}
  def instead(
        module,
        _settings,
        %{sandbox: true, stand_in: %{"outcome" => outcome} = given} = context
      ) do
    %{key: type} = Plugins.values(module)
    told(:stand_in, context, %{type: type, outcome: outcome})
    output = Map.get(given, "output") || %{}

    case outcome do
      "error" ->
        message = output["message"] || gettext("The sandbox answered error in its place.")
        {:error, %{message: message, retryable: false}}

      _outcome ->
        {:ok, %{outcome: outcome, output: Map.put(output, "stand_in", true), recorded: true}}
    end
  end

  def instead(module, settings, %{sandbox: true, stand_in: %{"mode" => "run"}} = context) do
    info = Plugins.values(module)

    case runs_for_real?(info) do
      true ->
        if info.effect != :none, do: told(:real, context, %{type: info.key})
        :run

      false ->
        instead(module, settings, Map.delete(context, :stand_in))
    end
  end

  def instead(module, settings, %{sandbox: true, stand_in: %{"mode" => "write"}} = context),
    do: answer(:effect, module, settings, context)

  def instead(_module, _settings, %{trial: id, stand_in: %{"mode" => "read"}}) when is_binary(id),
    do: :run

  def instead(module, settings, %{sandbox: true, stand_in: %{"mode" => "ask"}} = context) do
    case Plugins.values(module) do
      %{kind: :human, key: type} ->
        told(:asked, context, %{type: type})
        :run

      _not_a_person ->
        instead(module, settings, Map.delete(context, :stand_in))
    end
  end

  def instead(module, settings, %{sandbox: true} = context) do
    Plugins.values(module)
    |> why()
    |> answer(module, settings, context)
    |> sampled(settings, context)
  end

  def instead(_module, _settings, _context), do: :run

  defp sampled({:ok, answer}, %{connection: name}, %{site_id: site_id}) when is_binary(name) do
    case Missing.missing?(name, site_id) do
      true ->
        {:ok, Map.put(answer, :log, [%{level: "warn", message: unconnected(answer, name)}])}

      false ->
        {:ok, answer}
    end
  end

  defp sampled(answered, _settings, _context), do: answered

  defp unconnected(%{output: %{"sample" => true}}, name),
    do:
      plain("default", gettext_noop("A sample answer: \"{$name}\" is not connected yet."),
        name: name
      )

  defp unconnected(_no_answer, name),
    do:
      plain("default", gettext_noop("Only written down: \"{$name}\" is not connected yet."),
        name: name
      )

  @doc """
  What a sandbox run does with a step (`stand_in`, `MishkaAutomation.Engine.Walk.stand_in/2`) that reads and that the
  marks `held` hold for `hold` (`MishkaAutomation.Guard.Floor.held/2`): it writes it down, unless an answer stands
  in for it.
  """
  @spec held(map() | nil, MishkaAutomation.Guard.Floor.hold(), [
          MishkaAutomation.Guard.Words.mark()
        ]) :: map() | nil
  def held(%{"outcome" => _given} = stand_in, _hold, _held), do: stand_in
  def held(_stand_in, {_reads, _where}, [_one | _more]), do: %{"mode" => "write"}
  def held(stand_in, _hold, _held), do: stand_in

  @doc """
  Whether a step's sandbox choice (`MishkaAutomation.Workflow.Step.Sandbox`, or nil) fits its step
  type `module` with the step's `settings`: an answer names one of its outcomes
  (`MishkaAutomation.StepType.outcomes/2`) or `"error"`, and "Run it for real" is only for a type
  with `sandbox_runs`, or one with no effect that asks no person. The sentence names what to
  change.
  """
  @spec check_choice(module(), map() | nil, struct() | map() | nil) :: :ok | {:error, String.t()}
  def check_choice(_module, nil, _settings), do: :ok

  def check_choice(module, choice, settings) do
    info = Plugins.values(module)

    case {choice_value(choice, :mode), choice_value(choice, :outcome)} do
      {"answer", outcome} ->
        answers = MishkaAutomation.StepType.outcomes(module, settings) ++ ["error"]

        case outcome in answers do
          true ->
            :ok

          false ->
            {:error,
             plain("default", gettext_noop("Its sandbox answer must be one of: {$outcomes}."),
               outcomes: Enum.join(answers, ", ")
             )}
        end

      {"run", _outcome} ->
        case runs_for_real?(info) do
          true -> :ok
          false -> {:error, gettext("This step type cannot run for real in the sandbox.")}
        end

      _record ->
        :ok
    end
  end

  @doc """
  Whether a step of the type may be picked to "Run it for real" in the sandbox: its type has
  `sandbox_runs`, or it has no effect and asks no person (it runs so anyway).
  """
  @spec runs_for_real?(map()) :: boolean()
  def runs_for_real?(%{sandbox_runs: true}), do: true
  def runs_for_real?(%{kind: kind}) when kind in [:human, :agent], do: false
  def runs_for_real?(%{effect: :none}), do: true
  def runs_for_real?(_info), do: false

  @doc """
  What a step run of a sandbox run really reached: `:model` when it asked its model, which may cost
  money, `:outside` when it did something else for real (a step with an effect, or an AI step that
  failed before its model was asked), nil when it only read, asked a person or was written down.
  Its `model_calls` say whether a failed one asked its model; without them, only one that
  succeeded is said to have.
  """
  @spec reached(map()) :: :model | :outside | nil
  def reached(%{recorded: false, state: state, type: type} = step_run)
      when state in [:succeeded, :failed] do
    case {reaches(type), step_run} do
      {:model, %{state: :failed, model_calls: 0}} -> :outside
      {:model, %{state: :failed, model_calls: calls}} when is_integer(calls) -> :model
      {:model, %{state: :failed}} -> :outside
      {reach, _step_run} -> reach
    end
  end

  def reached(_step_run), do: nil

  @doc """
  What a step of the type `key` reaches when it runs for real: `:model` for an AI step, `:outside`
  for one with an effect, nil for a read, a person's step or a type that is not installed.
  """
  @spec reaches(String.t() | nil) :: :model | :outside | nil
  def reaches(key) do
    case Plugins.fetch(:step_types, key) do
      {:ok, module} -> module |> Plugins.values() |> reach()
      :error -> nil
    end
  end

  defp reach(%{kind: :human}), do: nil
  defp reach(%{kind: :ai}), do: :model
  defp reach(%{kind: :agent}), do: :outside
  defp reach(%{effect: :none}), do: nil
  defp reach(_changes_something), do: :outside

  defp choice_value(choice, key),
    do: Map.get(choice, key, Map.get(choice, Atom.to_string(key)))

  defp told(event, context, meta) do
    :telemetry.execute(
      [:mishka_cms, :automation_sandbox, event],
      %{},
      Map.merge(%{run_id: context[:run_id], step_id: context[:step_id]}, meta)
    )
  end

  defp why(%{kind: :human}), do: :person
  defp why(%{kind: :agent}), do: :effect
  defp why(%{effect: :none}), do: :run
  defp why(_info), do: :effect

  defp answer(:run, _module, _settings, _context), do: :run

  defp answer(why, module, settings, context) do
    %{outcomes: [outcome | _rest], key: type} = Plugins.values(module)
    told(:recorded, context, %{type: type, why: why})

    {:ok, %{outcome: outcome, output: output(why, module, settings, context), recorded: true}}
  end

  defp output(:person, _module, _settings, _context),
    do: %{"recorded" => true, "answered_by" => "sandbox"}

  defp output(:effect, module, settings, context) do
    written =
      Map.merge(
        %{"recorded" => true, "would" => preview(module, settings, context)},
        dry(module, settings, context)
      )

    case function_exported?(module, :sample, 2) do
      true -> module.sample(settings, context) |> Map.merge(written) |> Map.put("sample", true)
      false -> written
    end
  end

  # A trial asks the action itself whether it would take it, since nobody looks at what was written.
  defp dry(module, settings, %{trial: id} = context) when is_binary(id),
    do: %{"dry_check" => DryCheck.of(module, settings, context)}

  defp dry(_module, _settings, _context), do: %{}

  defp preview(module, settings, context) do
    case function_exported?(module, :preview, 2) do
      true -> module.preview(settings, context)
      false -> settings |> Shapes.to_data() |> Lines.received()
    end
  end
end
