# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Review do
  @moduledoc """
  The card an agent step waits on when its model asks for a tool a person approves first (#260):
  one card for the calls of one turn that ask, of the class Tool review
  (`MishkaAutomation.AI.CardClass.ToolReview`). A person says yes or no on it, so it says each call
  in words: the tool's readable name (`MishkaAutomation.Tools.readable/2`) and its arguments, a
  value under a name that reads like a secret hidden. What does not fit is never dropped in
  silence: a value cut short, an argument or a call left out says so and points to "The calls",
  which holds every call as the model sent it, with the tool's id. What a yes runs comes first in
  "If you approve, this happens next" (`first`, `MishkaAutomation.Decisions.Card`); the steps after
  the agent stand apart from them, as what follows only if the agent finishes, and when the turn was
  the last one a cap of the step allows the card says that the agent then stops (`then`).

  Who answers it is the step's `answered_by`, else the person who started the run. A rejection does
  not stop the run: the agent is told no, with the reason, and goes on without the tool
  (`on_reject: "told"`); a card nobody answered in time tells it the same.

  `approvals/2` reads the answer the step woke with as the loop's decisions, by call id:
  approved runs every call of the card, rejected or ended refuses each.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Tools

  @most_look 20_000
  @most_calls 8
  @most_arguments 8
  @most_value 300
  @most_value_of_several 120
  @first ["title", "name", "label", "subject", "to", "slug", "id", "text", "body"]
  @unseen ~r/[\p{Cc}\p{Zs}\x{200B}\x{200E}\x{200F}\x{2028}-\x{202E}\x{2060}-\x{2069}\x{FEFF}]+/u
  @effects %{undoable: "change", outside: "outside", permanent: "risky"}

  @doc """
  The decision of the `pending` calls (`%{"id", "tool", "arguments"}`) of turn `turn`, for a step
  with `settings` and the engine's `context`. `facts` is each tool's name and effect
  (`MishkaAutomation.AI.StepType.Agent.Tools.facts/1`), and `cap` the cap the step reaches with
  this turn (`MishkaAutomation.AI.StepType.Agent.Turn.cap/3`), nil while it may go on.
  """
  @spec decision([map()], pos_integer(), struct(), map(), map(), String.t() | nil) :: map()
  def decision(pending, turn, settings, context, facts \\ %{}, cap \\ nil) do
    tools = tools(pending, facts)

    %{
      kind: "approval",
      prompt: prompt(tools),
      title: title(tools),
      body: body(pending, facts),
      chips: chips(tools),
      look: look(pending),
      first: first(tools),
      then: then_ends(cap),
      proof: [
        %{"text" => gettext("Turn"), "value" => Integer.to_string(turn), "tone" => "ok"},
        %{
          "text" => gettext("Tool calls"),
          "value" => Integer.to_string(length(pending)),
          "tone" => "warn"
        }
      ],
      card_class: "tool_review",
      on_reject: "told",
      on_expire: "told",
      answered_by: answered_by(settings.answered_by, context[:actor]),
      expires_at: expires_at(context, settings.timeout_hours)
    }
  end

  # Each tool the calls ask for, once, with how many calls ask for it.
  defp tools(pending, facts) do
    counts = Enum.frequencies_by(pending, & &1["tool"])

    pending
    |> Enum.uniq_by(& &1["tool"])
    |> Enum.map(fn %{"tool" => id} ->
      %{id: id, name: name(id, facts), effect: facts[id][:effect], calls: counts[id]}
    end)
  end

  defp name(id, facts),
    do: (facts[id][:name] || Tools.readable(id, nil)) |> clean() |> String.slice(0, 80)

  defp prompt([tool]),
    do:
      plain("default", gettext_noop("{$tool}, as the person who started the run."),
        tool: times(tool)
      )

  defp prompt(tools),
    do:
      plain(
        "default",
        gettext_noop("{$count} different tools, as the person who started the run."),
        count: length(tools)
      )

  defp title([tool]),
    do: plain("default", gettext_noop("Let the agent use \"{$tool}\"?"), tool: tool.name)

  defp title(_tools), do: plain("default", gettext_noop("Let the agent use these tools?"), [])

  defp times(%{calls: 1, name: name}), do: name

  defp times(%{calls: calls, name: name}),
    do: plain("default", gettext_noop("{$tool}, {$count} times"), tool: name, count: calls)

  defp chips([_one]), do: []
  defp chips(tools), do: tools |> Enum.map(&String.slice(&1.name, 0, 60)) |> Enum.take(8)

  # What the yes runs, one line a tool, before the steps that follow.
  defp first(tools) do
    {shown, rest} = Enum.split(tools, @most_calls)

    Enum.map(shown, &%{"text" => times(&1), "effect" => Map.get(@effects, &1.effect, "read")}) ++
      rest_of(rest)
  end

  # How the step may end after a yes, and what the card says of it.
  defp then_ends(nil),
    do: %{
      "on" => "ok",
      "text" => plain("default", gettext_noop("Then, if the agent finishes"), [])
    }

  defp then_ends(cap), do: %{"on" => "capped", "text" => last_round(cap)}

  defp last_round("rounds"),
    do:
      plain("default", gettext_noop("Then the agent stops: this was the last round it has."), [])

  defp last_round("site_rounds"),
    do:
      plain(
        "default",
        gettext_noop("Then the agent stops: this was the last round the site's limit allows."),
        []
      )

  defp last_round("time"),
    do: plain("default", gettext_noop("Then the agent stops: its time is used up."), [])

  defp last_round(_cost),
    do: plain("default", gettext_noop("Then the agent stops: its cost limit is reached."), [])

  defp rest_of([]), do: []

  defp rest_of(rest) do
    [
      %{
        "text" =>
          plain(
            "default",
            gettext_noop(
              ~s|.input {$count :number}\n.match $count\none {{1 more tool, in "The calls"}}\n* {{{$count} more tools, in "The calls"}}|
            ),
            count: length(rest)
          ),
        "effect" => worst(rest)
      }
    ]
  end

  defp worst(tools) do
    found = MapSet.new(tools, & &1.effect)
    kind = Enum.find([:permanent, :outside, :undoable], &MapSet.member?(found, &1))
    Map.get(@effects, kind, "read")
  end

  ## The calls in words

  defp body(pending, facts) do
    {shown, rest} = Enum.split(pending, @most_calls)
    several? = match?([_one, _two | _more], pending)
    most = if several?, do: @most_value_of_several, else: @most_value

    shown
    |> Enum.with_index(1)
    |> Enum.map(fn {call, n} ->
      said(call, several? && "#{n}. #{name(call["tool"], facts)}", most)
    end)
    |> Kernel.++(more_calls(length(rest)))
    |> Enum.join("\n\n")
  end

  defp more_calls(0), do: []

  defp more_calls(count),
    do: [
      plain(
        "default",
        gettext_noop(
          ~s|.input {$count :number}\n.match $count\none {{And 1 more call. Read it in "The calls".}}\n* {{And {$count} more calls. Read them in "The calls".}}|
        ),
        count: count
      )
    ]

  defp said(call, head, most) do
    {shown, rest} = call["arguments"] |> arguments() |> Enum.split(@most_arguments)

    [head | Enum.map(shown, &argument(&1, most))]
    |> Kernel.++(nothing(shown))
    |> Kernel.++(more_arguments(length(rest)))
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  defp nothing([]), do: [plain("default", gettext_noop("It sends no values."), [])]
  defp nothing(_shown), do: []

  defp more_arguments(0), do: []

  defp more_arguments(count),
    do: [
      plain(
        "default",
        gettext_noop(
          ~s|.input {$count :number}\n.match $count\none {{And 1 more value, in "The calls".}}\n* {{And {$count} more values, in "The calls".}}|
        ),
        count: count
      )
    ]

  # The action's own arguments sit under "input" beside the hub's options: both are said, those a
  # person knows a record by first.
  defp arguments(%{} = arguments) do
    {input, options} = arguments |> Lines.received() |> Map.pop("input", %{})

    own =
      case input do
        %{} -> Enum.to_list(input)
        other -> [{"input", other}]
      end

    Enum.sort_by(own, &order/1) ++ Enum.sort_by(options, &order/1)
  end

  defp arguments(nil), do: []
  defp arguments(other), do: [{"input", Lines.received(other)}]

  defp order({name, _value}),
    do: {Enum.find_index(@first, &(&1 == name)) || length(@first), name}

  defp argument({name, value}, most) do
    label = name |> to_string() |> String.replace("_", " ") |> clean() |> String.slice(0, 60)
    String.capitalize(label) <> ": " <> cut(words(value), most)
  end

  defp words(nil), do: plain("default", gettext_noop("nothing"), [])
  defp words(true), do: plain("default", gettext_noop("yes"), [])
  defp words(false), do: plain("default", gettext_noop("no"), [])
  defp words(""), do: plain("default", gettext_noop("an empty text"), [])
  defp words(value) when is_binary(value), do: value |> Lines.received_text() |> clean()
  defp words(value) when is_number(value), do: to_string(value)
  defp words(value) when value == [] or value == %{}, do: words(nil)
  defp words(value) when is_list(value), do: Enum.map_join(value, ", ", &inner/1)

  defp words(%{} = value),
    do: Enum.map_join(value, ", ", fn {name, held} -> "#{clean(name)}: #{inner(held)}" end)

  defp inner(value) when is_map(value) and value != %{}, do: "(" <> words(value) <> ")"
  defp inner([_one | _more] = value), do: "(" <> words(value) <> ")"
  defp inner(value), do: words(value)

  # A value on one line, so none can pass for a line of the card, with no letter nobody sees.
  defp clean(text), do: text |> to_string() |> String.replace(@unseen, " ") |> String.trim()

  defp cut(text, most) do
    case String.length(text) - most do
      more when more > 0 ->
        plain(
          "default",
          gettext_noop("{$text}… (cut here, {$count} more letters in \"The calls\")"),
          text: String.slice(text, 0, most),
          count: more
        )

      _fits ->
        text
    end
  end

  ## Every call, as sent

  defp look(pending) do
    code =
      pending
      |> Enum.map(&Map.take(&1, ["tool", "arguments"]))
      |> Lines.received()
      |> Jason.encode!(pretty: true)

    %{"label" => gettext("The calls"), "code" => String.slice(code, 0, @most_look)}
    |> cut_look(String.length(code) - @most_look)
  end

  defp cut_look(look, more) when more > 0,
    do:
      Map.put(
        look,
        "text",
        plain(
          "default",
          gettext_noop(
            "The calls are longer than a card keeps: the last {$count} letters are cut. Say yes only if you know what they hold."
          ),
          count: more
        )
      )

  defp cut_look(look, _fits), do: look

  defp answered_by([_one | _more] = names, _actor), do: names
  defp answered_by(_none, %{id: id}), do: ["user:" <> id]
  defp answered_by(_none, _nobody), do: ["permission:admin:dashboard:automation:decision"]

  defp expires_at(_context, nil), do: nil

  defp expires_at(context, hours),
    do: DateTime.add(context[:now] || DateTime.utc_now(), hours * 3600, :second)

  @doc """
  The loop's decisions for the `pending` calls, from the answer the step woke with (`resume`):
  `%{id => :approve}` when approved, `%{id => {:deny, reason}}` when rejected (the person's
  note, else a sentence) or when nobody answered in time.
  """
  @spec approvals([map()], map()) :: %{String.t() => :approve | {:deny, String.t()}}
  def approvals(pending, resume) do
    decision = decided(resume)
    Map.new(pending, &{&1["id"], decision})
  end

  defp decided(%{"answer" => "approved"}), do: :approve

  defp decided(%{"answer" => "rejected", "note" => note}) when is_binary(note) and note != "",
    do: {:deny, note}

  defp decided(%{"timeout" => true}), do: {:deny, gettext("Nobody answered in time.")}
  defp decided(_rejected), do: {:deny, gettext("A person said no.")}
end
