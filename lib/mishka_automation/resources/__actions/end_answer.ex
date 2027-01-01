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
  | its step ended `stopped`: nobody said yes to a card of it (`MishkaAutomation.Decisions.Refused`) | `done` when something landed, else `stopped`, with who said no to what |
  | its step ended `refused` or `no_tools`, or it failed | `failed`, with why |
  | a person stopped it | `stopped` |

  An answer that did not do what was asked never looks as if nothing happened. It says why it ended
  (`note`), what it tried last (`tried`, kept as each refusal came) and what the person can say or do
  now (`next`).

  What the answer is about says the rest (`MishkaAutomation.Builder.Subject`): what its sentences are,
  whether a question could be about anything, and what is still to do. For a workflow that is its own
  Audit on the draft as it is saved now (`MishkaAutomationWeb.Builder.Document.problems/2`, what
  `workflows.check` answers), read as the person who asked, and only when something landed: what holds
  a publish and what is worth a look, not the notes that ask nothing of anyone. The cost is what the
  run's model calls cost.

  A question that names pictures of the media library (`media:<id>`, `MishkaAutomation.Builder.Pictures`)
  keeps them in `pictures`, which the talk shows small for the person to pick one (#412); the text says
  each by its words. An answer whose run looked for a picture and placed none says so in `no_picture`, and
  the talk leads to the library.

  Which model wrote it, when it ended and what that took stay with it (`answered_by` and `ended_at`,
  `MishkaAutomation.Spend.AnsweredBy`), for the small line under the answer (#434).

  One read for every run that ends, by the partial index on `run_id`; for an answer, one read each of
  the run, its turns and the names of its models, the Audit's own, and one update, for a failed one a
  read of its step, and in the page editor one of the pictures it names.

  ## Telemetry

  `[:mishka_cms, :automation_assistant, :answered]` with `%{duration: milliseconds, changed: count}`
  and `:site_id`, `:document_kind`, `:document_id`, `:run_id`, `:actor_id` and `:state`. Never what
  was asked or answered.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{AssistantMessage, People, Run, StepRun}
  alias MishkaAutomation.Builder.{Door, OtherDocument, Pictures, Subject}
  alias MishkaAutomation.Decisions.Refused
  alias MishkaAutomation.Spend.AnsweredBy
  alias MishkaCmsCore.Runtime.Media.Derivatives

  @answered [:mishka_cms, :automation_assistant, :answered]
  @ended [:succeeded, :failed, :cancelled, :skipped]
  @step "assistant"
  @again gettext_noop("Nothing was changed. Ask it again, or ask for a part of it.")
  @otherwise gettext_noop("Nothing was changed. Say how you want it instead.")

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
      %{state: :working} = message -> message |> settle() |> closed(message) |> kept()
      _none -> :ok
    end
  end

  def run(_input, _opts, _context), do: :ok

  @doc """
  The answer `message` as it stands now: ended when its run has, else as it was.
  """
  @spec settle(AssistantMessage.t()) :: AssistantMessage.t() | {:error, term()}
  def settle(message), do: message |> read() |> ended(message)

  # What it opened beside the page is of no more use. It is named by the ask, which an ended answer lost.
  defp closed(%AssistantMessage{state: state} = ended, was) when state != :working do
    if Door.there?(), do: OtherDocument.closed(was)
    ended
  end

  defp closed(going, _was), do: going

  defp kept({:error, error}), do: {:error, error}
  defp kept(_message), do: :ok

  defp read(message),
    do:
      Ash.get!(Run, message.run_id,
        action: :engine_read,
        tenant: message.site_id,
        authorize?: false,
        load: [:cost, :model_calls, :unpriced_calls]
      )

  # A run that only parked (its provider asked to slow down) goes on.
  defp ended(%{state: state} = run, message) when state in @ended do
    to_do = to_do(message)
    turns = AnsweredBy.turns(run, @step)
    calls = Enum.flat_map(turns, & &1.calls)

    message
    |> Ash.Changeset.for_update(
      :finish,
      run
      |> how(message, calls)
      |> led_on(run, message, to_do)
      |> with_pictures(message, calls)
      |> Map.merge(%{
        cost: run.cost,
        to_do: to_do,
        answered_by: AnsweredBy.of(run, turns, @step),
        ended_at: run.finished_at || DateTime.utc_now()
      }),
      tenant: message.site_id,
      authorize?: false
    )
    |> Ash.update()
    |> told(run, message)
  end

  defp ended(_going, message), do: message

  # The most a question shows; the model is asked for two or three.
  @shown 4

  # No id of a picture is left in the words, and a question shows the pictures it names.
  defp with_pictures(ended, message, calls) do
    case Pictures.tool() in Subject.of(message.document_kind).finding() do
      true -> ended |> shown(message) |> looked(message, calls)
      false -> ended
    end
  end

  defp shown(%{text: "" <> text} = ended, message) do
    pictures = text |> Pictures.ids() |> Pictures.shown(message.site_id)
    words = Map.new(pictures, fn {id, media} -> {id, Pictures.alt(media)} end)
    said = &(&1 |> Pictures.reworded(words) |> String.trim())

    case ended.state do
      :asks ->
        Map.merge(ended, %{
          text: said.(question(text)),
          pictures: text |> Pictures.ids() |> kept_of(pictures)
        })

      _told ->
        Map.put(ended, :text, said.(text))
    end
  end

  defp shown(ended, _message), do: ended

  defp question(text) do
    case Pictures.unlisted(text) do
      "" -> text
      question -> question
    end
  end

  defp kept_of(ids, pictures) do
    for id <- Enum.take(ids, @shown), media = pictures[id] do
      %{"id" => id, "name" => Pictures.alt(media), "thumb" => Derivatives.url(media, :thumb)}
    end
  end

  defp looked(%{pictures: [_one | _more]} = ended, _message, _calls), do: ended

  # A change that left a picture out which was there to take did not want one.
  defp looked(ended, %{changed: changed}, calls) do
    looks = Enum.filter(calls, &(&1["tool"] == Pictures.tool() and &1["state"] == "ran"))

    none? =
      looks != [] and not Enum.any?(calls, &placed?/1) and
        (changed == [] or Enum.all?(looks, &found_none?/1))

    Map.put(ended, :no_picture, none?)
  end

  defp found_none?(%{"result" => "" <> result}),
    do: match?({:ok, %{"pictures" => []}}, JSON.decode(result))

  defp found_none?(_unkept), do: false

  defp placed?(%{"tool" => "builder:document:apply", "state" => state, "arguments" => arguments})
       when state in ["ran", "approved"],
       do: arguments |> JSON.encode!() |> Pictures.ids() != []

  defp placed?(_call), do: false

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

  defp how(%{state: :cancelled} = run, _message, _calls),
    do: %{state: :stopped, note: run.error || said(gettext_noop("A person stopped it."))}

  defp how(run, message, calls), do: run.data |> step() |> how(run, message, calls)

  defp step(%{"steps" => %{@step => %{} = step}}), do: step
  defp step(_data), do: %{}

  defp how(%{"outcome" => "ok", "output" => %{"text" => text}}, run, message, calls)
       when is_binary(text),
       do: run |> answered(message, text, calls) |> Map.put(:text, named(text, message))

  # A person said no to a part of it, or nobody answered: what else it did stays.
  defp how(%{"outcome" => "stopped", "output" => %{"text" => text}}, run, message, _calls) do
    note = Refused.why_not(run.id, run.site_id)
    answer = %{text: text && named(text, message), note: note, tried: []}

    case message.changed do
      [] -> Map.merge(answer, %{state: :stopped, next: said(@otherwise)})
      _some -> Map.put(answer, :state, :done)
    end
  end

  defp how(
         %{"outcome" => "capped", "output" => %{"capped" => cap} = output},
         _run,
         message,
         _calls
       ),
       do: %{
         state: :stopped,
         text: output["text"],
         note: capped(cap),
         tried: tried(true, message)
       }

  defp how(%{"outcome" => _short, "output" => %{"why" => why}}, _run, _message, _calls)
       when is_binary(why),
       do: %{state: :failed, note: why}

  defp how(_none, run, _message, _calls),
    do: %{state: :failed, note: failed(run) || said(gettext_noop("The model gave no answer."))}

  # A model that names a person by the id a step's settings hold them by, whole or as its first part.
  @person_id ~r/(?:user:)?([0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})/

  defp named(text, %{person_id: asked_by}) do
    ids = @person_id |> Regex.scan(text, capture: :all_but_first) |> List.flatten()
    short = asked_by && binary_part(asked_by, 0, 8)
    shortened? = is_binary(short) and String.contains?(text, short)

    case People.by_id(if(shortened?, do: [asked_by | ids], else: ids), nil) do
      people when people == %{} ->
        text

      people ->
        text = Regex.replace(@person_id, text, &(get_in(people, [&2, :name]) || &1))
        name = get_in(people, [asked_by, :name])

        if shortened? and name,
          do: String.replace(text, ["user:" <> short, short], name),
          else: text
    end
  end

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
  defp answered(_run, %{trial: %{}} = message, text, _calls) do
    case {message.changed, ends_asking?(text)} do
      {[], true} -> %{state: :asks}
      _told -> %{state: :done}
    end
  end

  defp answered(%{input: %{"text" => asked}}, %{changed: []} = message, text, calls) do
    subject = Subject.of(message.document_kind)

    cond do
      ends_asking?(Pictures.unlisted(text)) -> %{state: :asks}
      message.tried != [] -> %{state: :stopped, next: said(@again)}
      not asks?(asked) -> %{state: :asks}
      not built?(calls, subject) -> %{state: :done}
      subject.anything?(message) -> %{state: :done, next: says(message, :answered)}
      true -> %{state: :asks}
    end
  end

  defp answered(_run, _changed, _text, _calls), do: %{state: :done}

  defp built?(calls, subject), do: Enum.any?(calls, &(&1["tool"] in subject.building()))

  defp asks?(text), do: is_binary(text) and String.match?(text, ~r/[?؟？]/u)

  # What it tried, and what the person can say or do now, unless it ended as they asked.
  defp led_on(%{state: :done} = ended, _run, _message, _to_do), do: ended

  defp led_on(%{state: :asks, text: text} = ended, _run, message, _to_do) do
    cond do
      asks?(text) ->
        ended

      Subject.of(message.document_kind).anything?(message) ->
        Map.put(ended, :next, says(message, :answered))

      true ->
        Map.put(ended, :next, says(message, :asks))
    end
  end

  defp led_on(ended, run, message, to_do),
    do:
      ended
      |> Map.put_new_lazy(:tried, fn -> tried(asked?(run), message) end)
      |> Map.put_new_lazy(:next, fn -> next(ended.state, message, to_do) end)

  # Whether the model was asked at all: a budget or a person may have ended it before.
  defp asked?(%{cost: %Decimal{} = cost}), do: Decimal.positive?(cost)
  defp asked?(_no_cost), do: false

  # Ended before it sent a change, after a model was asked.
  defp tried(true, %{changed: [], tried: []} = message), do: [says(message, :looked)]

  defp tried(_asked?, %{tried: tried}), do: tried

  defp next(_state, %{changed: [_landed | _more]} = message, to_do),
    do: says(message, if(Enum.any?(to_do, &missing?/1), do: :mend, else: :ready))

  defp next(state, message, _to_do), do: says(message, state)

  defp says(%{document_kind: kind}, ending), do: said(Subject.of(kind).says(ending))

  defp capped(cap) when cap in ["rounds", "site_rounds"],
    do: said(gettext_noop("It reached the most model calls one message may make."))

  defp capped("tool_calls"),
    do: said(gettext_noop("It reached the most tool calls one message may make."))

  defp capped("time"), do: said(gettext_noop("It reached the most time one message may take."))
  defp capped("cost"), do: said(gettext_noop("It reached the most one message may cost."))
  defp capped(_cap), do: said(gettext_noop("It reached a limit of one message."))

  defp said(sentence), do: plain("default", sentence, [])

  defp to_do(%{changed: []}), do: []

  defp to_do(%{document_kind: kind} = message), do: Subject.of(kind).to_do(message)
end
