# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.EndAnswer do
  @moduledoc """
  `MishkaAutomation.AssistantMessage`'s `:end_answer` (a run ended, `:run_ended`, delivered by
  `AshOban.Signals` after commit): when the run was started for an answer of the assistant that is
  still `working`, the answer ends as the run did (`:finish`).

  | The run | The answer |
  |---|---|
  | its step ended `ok` | `done`, or `asks` when nothing landed: it is the person's turn. Only a question of theirs answered with no change is `done` |
  | its step ended `ok` after a try of the draft | `done`, or `asks` when it ends in a question and changed nothing |
  | its step ended `capped` | `stopped`, with the limit it reached |
  | its step ended `refused` or `no_tools`, or it failed | `failed`, with why |
  | a person stopped it | `stopped` |

  An answer that did not do what was asked never looks as if nothing happened. It says why it ended
  (`note`), what it tried last (`tried`, kept as each refusal came) and what the person can say or do
  now (`next`).

  What is still to do is the workflow's own Audit on the draft as it is saved now
  (`MishkaAutomationWeb.Builder.Document.problems/2`, what `workflows.check` answers), read as the
  person who asked, and only when something landed: what holds a publish and what is worth a look,
  not the notes that ask nothing of anyone. The cost is what the run's model calls cost.

  One read for every run that ends, by the partial index on `run_id`; for an answer, one read of
  the run, the Audit's own, and one update, and for a failed one a read of its step.

  ## Telemetry

  `[:mishka_cms, :automation_assistant, :answered]` with `%{duration: milliseconds, changed: count}`
  and `:site_id`, `:document_kind`, `:document_id`, `:run_id`, `:actor_id` and `:state`. Never what
  was asked or answered.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{AgentTurn, AssistantMessage, Run, StepRun}
  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomationWeb.Builder.Document

  @answered [:mishka_cms, :automation_assistant, :answered]
  @ended [:succeeded, :failed, :cancelled, :skipped]
  @step "assistant"
  @to_do_most 20
  @waits "waits_each_time"
  # The tools a model uses for a wish, not for a question about what is there.
  @building ~w(workflows.step_types workflows.apply)

  @doc "The telemetry event of an answer that ended."
  @spec answered_event() :: [atom()]
  def answered_event, do: @answered

  @doc "The id of the one step of an assistant's run."
  @spec step_id() :: String.t()
  def step_id, do: @step

  @doc """
  Whether a line of `to_do` names something that is missing in the draft. A publish waits for the
  first try in the sandbox too, but that is the person's own look at a draft that is right.
  """
  @spec missing?(map()) :: boolean()
  def missing?(line), do: line["holds"] == true and line["try"] != true

  @doc """
  What stops a publish of the draft the answer `message` changed, as lines of `to_do`, but for the
  first try in the sandbox.
  """
  @spec left(AssistantMessage.t()) :: [map()]
  def left(message), do: message |> to_do() |> Enum.filter(&missing?/1)

  @doc "Whether `text` ends in a question to the person, in any of the scripts with a mark of its own."
  @spec ends_asking?(String.t() | nil) :: boolean()
  def ends_asking?(text),
    do: is_binary(text) and String.match?(text, ~r/[?؟？][\s"')*_]*$/u)

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{signal: %{run_id: run_id}}, tenant: site_id}, _opts, _context)
      when is_binary(run_id) and is_binary(site_id) do
    case AssistantMessage.of_run(run_id, site_id) do
      %{state: :working} = message -> message |> settle() |> kept()
      _none -> :ok
    end
  end

  def run(_input, _opts, _context), do: :ok

  @doc """
  The answer `message` as it stands now: ended when its run has, else as it was.
  """
  @spec settle(AssistantMessage.t()) :: AssistantMessage.t() | {:error, term()}
  def settle(message), do: message |> read() |> ended(message)

  defp kept({:error, error}), do: {:error, error}
  defp kept(_message), do: :ok

  defp read(message),
    do:
      Ash.get!(Run, message.run_id,
        action: :engine_read,
        tenant: message.site_id,
        authorize?: false,
        load: [:cost]
      )

  # A run that only parked (its provider asked to slow down) goes on.
  defp ended(%{state: state} = run, message) when state in @ended do
    to_do = to_do(message)

    message
    |> Ash.Changeset.for_update(
      :finish,
      run
      |> how(message)
      |> led_on(run, message, to_do)
      |> Map.merge(%{cost: run.cost, to_do: to_do}),
      tenant: message.site_id,
      authorize?: false
    )
    |> Ash.update()
    |> told(run, message)
  end

  defp ended(_going, message), do: message

  defp told({:ok, message}, run, _was) do
    :telemetry.execute(
      @answered,
      %{
        duration: DateTime.diff(DateTime.utc_now(), message.inserted_at, :millisecond),
        changed: length(message.changed)
      },
      %{
        site_id: message.site_id,
        document_kind: message.document_kind,
        document_id: message.document_id,
        run_id: run.id,
        actor_id: message.person_id,
        state: message.state
      }
    )

    message
  end

  # Two signals of one run (it was stopped as it ended): the first ended the answer.
  defp told({:error, %{errors: [%Ash.Error.Changes.StaleRecord{} | _rest]}}, _run, message),
    do: AssistantMessage.of_run(message.run_id, message.site_id)

  defp told({:error, error}, _run, _message), do: {:error, error}

  defp how(%{state: :cancelled} = run, _message),
    do: %{state: :stopped, note: run.error || said(gettext_noop("A person stopped it."))}

  defp how(run, message), do: run.data |> step() |> how(run, message)

  defp step(%{"steps" => %{@step => %{} = step}}), do: step
  defp step(_data), do: %{}

  defp how(%{"outcome" => "ok", "output" => %{"text" => text}}, run, message)
       when is_binary(text),
       do: run |> answered(message, text) |> Map.put(:text, text)

  defp how(%{"outcome" => "capped", "output" => %{"capped" => cap} = output}, _run, message),
    do: %{state: :stopped, text: output["text"], note: capped(cap), tried: tried(true, message)}

  defp how(%{"outcome" => _short, "output" => %{"why" => why}}, _run, _message)
       when is_binary(why),
       do: %{state: :failed, note: why}

  defp how(_none, run, _message),
    do: %{state: :failed, note: failed(run) || said(gettext_noop("The model gave no answer."))}

  # The step's own sentence: the run's begins with the name of the step, which nobody drew.
  defp failed(run) do
    StepRun
    |> Ash.Query.for_read(:of_run, %{run_id: run.id}, tenant: run.site_id, authorize?: false)
    |> Ash.read!()
    |> Enum.find_value(run.error, & &1.error)
  end

  # A wish whose change was refused was not done, so it can be asked again as it was: a page that was
  # loaded again while the answer worked refuses all it sends.
  # A wish that changed nothing waits for the person, whatever the model wrote. A question of theirs
  # is answered, unless it was a wish said as one ("Can you take care of the comments?"): the answer
  # ends with a question back, or the model looked for steps to build it from and the draft had none
  # the question could be about.
  # A try of the draft was asked for and told; a fix it proposes is a question back.
  defp answered(_run, %{trial: %{}} = message, text) do
    case {message.changed, ends_asking?(text)} do
      {[], true} -> %{state: :asks}
      _told -> %{state: :done}
    end
  end

  defp answered(%{input: %{"text" => asked}} = run, %{changed: []} = message, text) do
    cond do
      ends_asking?(text) -> %{state: :asks}
      message.tried != [] -> %{state: :stopped, next: said(next(:refused))}
      not asks?(asked) -> %{state: :asks}
      not built?(run) -> %{state: :done}
      steps?(message) -> %{state: :done, next: said(next(:as_it_was))}
      true -> %{state: :asks}
    end
  end

  defp answered(_run, _changed, _text), do: %{state: :done}

  # Read for a question that changed nothing only.
  defp built?(run) do
    AgentTurn
    |> Ash.Query.for_read(:of_step, %{run_id: run.id, step_id: @step},
      tenant: run.site_id,
      authorize?: false
    )
    |> Ash.Query.select([:calls])
    |> Ash.read!()
    |> Enum.flat_map(& &1.calls)
    |> Enum.any?(&(&1["tool"] in @building))
  end

  defp steps?(%{document_id: id, site_id: site_id}) do
    case MishkaAutomation.get_workflow(id, tenant: site_id, authorize?: false) do
      {:ok, %{draft: %{"steps" => [_one | _more]}}} -> true
      _empty -> false
    end
  end

  defp asks?(text), do: is_binary(text) and String.match?(text, ~r/[?؟？]/u)

  # What it tried, and what the person can say or do now, unless it ended as they asked.
  defp led_on(%{state: :done} = ended, _run, _message, _to_do), do: ended

  defp led_on(%{state: :asks, text: text} = ended, _run, message, _to_do) do
    cond do
      asks?(text) -> ended
      steps?(message) -> Map.put(ended, :next, said(next(:as_it_was)))
      true -> Map.put(ended, :next, said(next(:empty)))
    end
  end

  defp led_on(ended, run, message, to_do),
    do:
      ended
      |> Map.put_new_lazy(:tried, fn -> tried(asked?(run), message) end)
      |> Map.put_new_lazy(:next, fn -> said(next(ended.state, message, to_do)) end)

  # Whether the model was asked at all: a budget or a person may have ended it before.
  defp asked?(%{cost: %Decimal{} = cost}), do: Decimal.positive?(cost)
  defp asked?(_no_cost), do: false

  # Ended before it sent a change, after a model was asked: it read, and looked for steps.
  defp tried(true, %{changed: [], tried: []}),
    do: [said(gettext_noop("It read the draft and looked for steps, and sent no change yet."))]

  defp tried(_asked?, %{tried: tried}), do: tried

  defp next(:empty),
    do:
      gettext_noop(
        "Nothing was changed. What should the workflow do first, and when should it start?"
      )

  defp next(:refused),
    do: gettext_noop("Nothing was changed. Ask it again, or ask for a part of it.")

  defp next(:as_it_was),
    do: gettext_noop("The draft is as it was. If you want something changed in it, say what.")

  defp next(_state, %{changed: [_landed | _more]}, to_do) do
    case Enum.any?(to_do, &missing?/1) do
      true ->
        gettext_noop(
          "What it changed is in the draft. Look at it, and say what is still missing."
        )

      false ->
        gettext_noop(
          "What it changed is in the draft, and nothing in it has to be fixed first: it is ready to look at and to try in the sandbox."
        )
    end
  end

  defp next(:stopped, _message, _to_do),
    do:
      gettext_noop(
        "Nothing was changed. Ask for a part of it first, such as how it starts and its first step."
      )

  defp next(:failed, _message, _to_do),
    do:
      gettext_noop(
        "Nothing was changed. Ask for a part of it, ask again later, or change the draft by hand."
      )

  defp capped(cap) when cap in ["rounds", "site_rounds"],
    do: said(gettext_noop("It reached the most model calls one message may make."))

  defp capped("tool_calls"),
    do: said(gettext_noop("It reached the most tool calls one message may make."))

  defp capped("time"), do: said(gettext_noop("It reached the most time one message may take."))
  defp capped("cost"), do: said(gettext_noop("It reached the most one message may cost."))
  defp capped(_cap), do: said(gettext_noop("It reached a limit of one message."))

  defp said(sentence), do: plain("default", sentence, [])

  defp to_do(%{changed: []}), do: []

  # Read as who asked, a master too, whom no read of a site's people finds.
  defp to_do(%{document_id: id, site_id: site_id, person_id: "" <> person_id}) do
    with {:ok, person} <- Actor.lookup(%{"id" => person_id}),
         ctx = %{actor: person, site_id: site_id, id: id, params: %{"id" => id}, token: nil},
         {:ok, %{document: document}} <- Document.load(ctx) do
      document
      |> Document.problems(ctx)
      |> Enum.filter(&(&1.rule == @waits or &1.level not in [:ok, :note]))
      |> Enum.sort_by(&(&1.rule != @waits))
      |> Enum.take(@to_do_most)
      |> Enum.map(&problem/1)
    else
      _gone_or_closed -> []
    end
  end

  defp to_do(_asked_by_nobody_left), do: []

  # That a run nobody starts by hand waits for one at each step is told with the way to change it:
  # an answer that says what it does every Monday would leave it out.
  defp problem(%{rule: @waits, message: message, suggestion: suggestion} = problem),
    do: %{"level" => to_string(problem.level), "message" => "#{message}. #{suggestion}"}

  defp problem(problem) do
    %{
      "level" => to_string(problem.level),
      "message" => to_string(problem.message),
      "holds" => Publishing.holds?(problem) || nil,
      "try" => problem[:rule] == "sandbox" || nil,
      "step" => problem[:node],
      "group" => problem[:container],
      "pipe" => problem[:edge]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end
end
