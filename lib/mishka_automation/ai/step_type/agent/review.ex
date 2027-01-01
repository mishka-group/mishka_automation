# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Review do
  @moduledoc """
  The card an agent step waits on when its model asks for a tool a person approves first (#260):
  one card for the calls of one turn that ask, of the class Tool review
  (`MishkaAutomation.AI.CardClass.ToolReview`). A person says yes or no on it, so it says each call
  in words: the tool's readable name (`MishkaAutomation.Tools.readable/2`) and its arguments, as
  the card of a "Use a CMS tool" step says them (`MishkaAutomation.Tools.Handed`). What does not
  fit is never dropped in silence: a value cut short, an argument or a call left out says so and
  points to "The calls", which holds every call as the model sent it, its secrets hidden, with the
  tool's id. What a yes runs comes first in
  "If you approve, this happens next" (`first`, `MishkaAutomation.Decisions.Card`); the steps after
  the agent stand apart from them, as what follows only if the agent finishes, and when the turn was
  the last one a cap of the step allows the card says that the agent then stops (`then`).

  Who answers it is the step's `answered_by` (the workflow's people when it names nobody,
  `MishkaAutomation.Workflow.Answerers`), else the person who started the run. A rejection does
  not stop the run: the agent is told no, with the reason, and goes on without the tool
  (`on_reject: "told"`); a card nobody answered in time tells it the same, and so does one whose
  tools' server was removed (`outside`, `MishkaAutomation.Hub.AskedCard.server_removed/1`).

  `approvals/2` reads the answer the step woke with as the loop's decisions, by call id:
  approved runs every call of the card, rejected or ended refuses each.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Assistant.Card
  alias MishkaAutomation.Guard.Floor
  alias MishkaAutomation.Hub.{Asked, Servers}
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Handed

  @most_calls 8
  @most_value 300
  @most_value_of_several 120
  @effects %{undoable: "change", outside: "outside", permanent: "risky"}

  @doc """
  The decision of the `pending` calls (`%{"id", "tool", "arguments"}`) of turn `turn`, for a step
  with `settings` and the engine's `context`. `facts` is each tool's name and effect
  (`MishkaAutomation.AI.StepType.Agent.Tools.facts/1`). `at` is where the step stands: `:cap`, the cap it reaches
  with this turn (`MishkaAutomation.AI.StepType.Agent.Turn.cap/3`), nil while it may go on, and `:unread`, the marks
  of words from outside its calls ask for (`MishkaAutomation.AI.StepType.Agent.Tools.unread/1`).
  """
  @spec decision([map()], pos_integer(), struct(), map(), map(), map()) :: map()
  def decision(pending, turn, settings, context, facts \\ %{}, at \\ %{}) do
    tools = tools(pending, facts)
    marks = at[:unread] || []

    %{
      kind: "approval",
      prompt: prompt(tools, context[:started_by_kind]),
      title: title(tools),
      body: body(pending, facts),
      chips: chips(tools),
      look: pending |> Enum.map(&Map.take(&1, ["tool", "arguments"])) |> Handed.look(place()),
      first: first(tools),
      then: then_ends(at[:cap]),
      touched: marks,
      proof: [
        %{"text" => gettext("Turn"), "value" => Integer.to_string(turn), "tone" => "ok"},
        %{
          "text" => gettext("Tool calls"),
          "value" => Integer.to_string(length(pending)),
          "tone" => "warn"
        }
      ],
      card_class: "tool_review",
      outside: tools |> Enum.map(& &1.id) |> Servers.only_prefix(),
      handed: marked(pending, facts),
      calls: outside_calls(pending, facts),
      on_reject: "told",
      on_expire: "told",
      answered_by: answered_by(settings.answered_by, context[:actor]),
      expires_at: expires_at(context, settings.timeout_hours)
    }
    |> Map.merge(Floor.card(marks, :agent))
    |> Map.merge(Card.words(context, Enum.map(tools, & &1.name)))
  end

  # What a yes holds to of the outside servers' tools the calls ask for; nil with none.
  defp marked(pending, facts),
    do:
      Asked.seal(
        for %{"tool" => id} <- pending, mark = facts[id][:mark], uniq: true, do: {id, mark}
      )

  # Those tools with the words the card says of each, so it is drawn again once a server changes one.
  defp outside_calls(pending, facts),
    do:
      for(
        %{"tool" => id} <- pending,
        does = facts[id][:does],
        uniq: true,
        do: %{name: id, does: does}
      )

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
    do: (facts[id][:name] || Tools.readable(id, nil)) |> Handed.clean() |> String.slice(0, 80)

  # A bot acts under its own account (`MishkaAutomation.Bots.Account`), whoever wrote to it.
  defp prompt([tool], :bot),
    do: plain("default", gettext_noop("{$tool}, with the bot's own rights."), tool: times(tool))

  defp prompt(tools, :bot),
    do:
      plain("default", gettext_noop("{$count} different tools, with the bot's own rights."),
        count: length(tools)
      )

  defp prompt([tool], _started_by),
    do:
      plain("default", gettext_noop("{$tool}, as the person who started the run."),
        tool: times(tool)
      )

  defp prompt(tools, _started_by),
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
      head = if several?, do: "#{n}. #{name(call["tool"], facts)}"
      said(call, [head, facts[call["tool"]][:does]], most)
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

  defp said(call, heads, most) do
    (heads ++ Handed.lines(call["arguments"], place(), most))
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  # Where the whole of every call is: the card's button, and what a line cut short points to.
  defp place, do: gettext("The calls")

  defp answered_by([_one | _more] = names, _actor), do: names
  defp answered_by(_none, %{id: id}), do: ["user:" <> id]
  defp answered_by(_none, _nobody), do: ["permission:admin:dashboard:automation:decision"]

  defp expires_at(_context, nil), do: nil

  defp expires_at(context, hours),
    do: DateTime.add(context[:now] || DateTime.utc_now(), hours * 3600, :second)

  @doc """
  The loop's decisions for the `pending` calls, from the answer the step woke with (`resume`):
  `%{id => :approve}` when approved, `%{id => {:deny, reason}}` when rejected (the person's
  note, else a sentence), when nobody answered in time or when their server was removed, and
  for an outside server's tool when one changed between the yes and the call (`facts`, of now): the
  card's other calls run. One that changed while the card waited draws it again
  (`MishkaAutomation.Hub.AskedCard.tools_changed/1`).
  """
  @spec approvals([map()], map(), map()) :: %{String.t() => :approve | {:deny, String.t()}}
  def approvals(pending, resume, facts \\ %{}) do
    decision = decided(resume)
    held? = resume["handed"] in [nil, marked(pending, facts)]

    Map.new(
      pending,
      &{&1["id"], if(held? or not outside?(&1), do: decision, else: held(decision))}
    )
  end

  # A yes to an outside server's tool belongs to the words the card showed.
  defp held(:approve),
    do:
      {:deny,
       gettext(
         "A tool of an outside server changed after the person was asked, so it did not run. Read it again, and ask again if it is still needed."
       )}

  defp held(decision), do: decision

  defp outside?(%{"tool" => "outside:" <> _tool}), do: true
  defp outside?(_call), do: false

  defp decided(%{"answer" => "approved"}), do: :approve

  defp decided(%{"answer" => "rejected", "note" => note}) when is_binary(note) and note != "",
    do: {:deny, note}

  defp decided(%{"timeout" => true}), do: {:deny, gettext("Nobody answered in time.")}

  defp decided(%{"gone" => server}),
    do:
      {:deny,
       plain(
         "default",
         gettext_noop("The server \"{$server}\" was removed, so this tool can't run any more."),
         server: server
       )}

  defp decided(_rejected), do: {:deny, gettext("A person said no.")}
end
