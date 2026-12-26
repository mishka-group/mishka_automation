# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AgentTest do
  @moduledoc """
  The parts of an agent step (`ai.agent`, #260) that need no run: a turn kept as parts comes back
  the same, reasoning and tool results included; a paused round's calls are found again; each cap
  stops a new turn; a hub tool's name is one a provider takes; a card's answer becomes the loop's
  decisions; and a Tool review card says the agent is told no.
  """
  use ExUnit.Case, async: true

  alias AshAi.{ToolLoop, Transcript}
  alias MishkaAutomation.AI.StepType.Agent
  alias MishkaAutomation.AI.StepType.Agent.{Review, Settings, Tools, Turn}
  alias MishkaAutomation.Decisions.Card
  alias ReqLLM.{Context, Message}
  alias ReqLLM.Message.ContentPart

  defp assistant_with_call do
    %Message{
      role: :assistant,
      content: [
        ContentPart.thinking("I should read first.", %{signature: "sig"}),
        ContentPart.text("Let me look.")
      ],
      tool_calls: [ReqLLM.ToolCall.new("toolu_1", "hub_test-project-read", ~s({"limit":2}))]
    }
  end

  describe "a turn kept as parts" do
    test "comes back with its reasoning, its tool call and its tool result" do
      messages = [assistant_with_call(), Context.tool_result("toolu_1", ~s([{"id":"p1"}]))]

      back =
        messages
        |> Transcript.to_parts()
        |> JSON.encode!()
        |> JSON.decode!()
        |> Transcript.from_parts()

      assert [%{role: :assistant} = said, %{role: :tool, tool_call_id: "toolu_1"} = result] = back

      assert Enum.any?(
               said.content,
               &(&1.type == :thinking and &1.text == "I should read first.")
             )

      assert Enum.any?(said.content, &(&1.type == :text and &1.text == "Let me look."))
      assert [%{id: "toolu_1"}] = said.tool_calls
      assert inspect(result.content) =~ "p1"
    end

    test "a round paused before its tools finds its calls again" do
      parts = Transcript.to_parts([assistant_with_call()])
      messages = [Context.user("Goal") | Transcript.from_parts(parts)]

      assert [%{id: "toolu_1", name: "hub_test-project-read"}] =
               ToolLoop.pending_tool_calls(messages)

      answered = messages ++ [Context.tool_result("toolu_1", "[]")]
      assert ToolLoop.pending_tool_calls(answered) == []
    end
  end

  describe "the caps" do
    defp settings(attrs \\ %{}) do
      {:ok, settings} = Settings.builder(Map.merge(%{prompt: "Goal"}, attrs))
      settings
    end

    defp turn(attrs), do: Map.merge(%{ran_ms: 0, cost: Decimal.new(0)}, attrs)

    test "a new turn under every cap goes on" do
      assert Turn.cap(settings(), [turn(%{})], 12) == nil
    end

    test "its rounds" do
      assert Turn.cap(settings(%{rounds: 2}), [turn(%{}), turn(%{})], 12) == "rounds"
    end

    test "the site's limit where it is the lower one, and its own where they are the same" do
      two = [turn(%{}), turn(%{})]
      assert Turn.cap(settings(%{rounds: 5}), two, 2) == "site_rounds"
      assert Turn.cap(settings(%{rounds: 5}), two, 3) == nil
      assert Turn.cap(settings(%{rounds: 2}), two, 2) == "rounds"
      assert Turn.capped_text("site_rounds") =~ "the site's limit on rounds"
    end

    test "the minutes its turns took together" do
      assert Turn.cap(
               settings(%{max_minutes: 1}),
               [
                 turn(%{ran_ms: 40_000}),
                 turn(%{ran_ms: 20_000})
               ],
               12
             ) ==
               "time"
    end

    test "what its turns cost together" do
      turns = [turn(%{cost: Decimal.new("0.30")}), turn(%{cost: Decimal.new("0.25")})]
      assert Turn.cap(settings(%{max_cost: 0.5}), turns, 12) == "cost"
      assert Turn.cap(settings(%{max_cost: 1}), turns, 12) == nil
    end

    test "a turn whose model has no known price adds nothing to its cost" do
      turns = for _turn <- 1..5, do: turn(%{cost_from: :none})
      assert Turn.cap(settings(%{max_cost: 0.01}), turns, 12) == nil
      assert Turn.cap(settings(%{max_cost: 0.01, rounds: 5}), turns, 12) == "rounds"
    end

    test "each is said in its log line" do
      for cap <- ~w(rounds time cost tool_calls), do: assert(Turn.capped_text(cap) =~ "cap on")
    end
  end

  describe "its settings" do
    test "a tool it asks before must be one of its tools" do
      assert :ok = Agent.check_settings(settings(%{tools: ["a.b"], ask_before: ["a.b"]}))

      assert {:error, message} =
               Agent.check_settings(settings(%{tools: ["a.b"], ask_before: ["c.d"]}))

      assert message =~ "c.d"
    end

    test "rounds are 1 to 20" do
      assert {:error, _errors} = Settings.builder(%{prompt: "Goal", rounds: 21})
      assert %{rounds: 6, max_tool_calls: 20, max_minutes: 10} = settings()
    end
  end

  describe "a hub tool's name" do
    test "is one a provider takes, and never one already taken" do
      assert Tools.wire_name("runs.read", %{}) == "runs-read"
      assert Tools.wire_name("outside:issues:close", %{}) == "outside-issues-close"
      assert Tools.wire_name("runs.read", %{"runs-read" => :taken}) == "runs-read-2"
      assert ReqLLM.Tool.valid_name?(Tools.wire_name("blog:blog_post:read", %{}))
    end
  end

  describe "a tool card" do
    @pending [
      %{"id" => "c1", "tool" => "a.b", "arguments" => %{}},
      %{"id" => "c2", "tool" => "a.c", "arguments" => %{}}
    ]

    test "approved, runs every call it held" do
      assert %{"c1" => :approve, "c2" => :approve} =
               Review.approvals(@pending, %{"answer" => "approved"})
    end

    test "rejected, tells the model the person's reason" do
      assert %{"c1" => {:deny, "Not now."}} =
               Review.approvals(@pending, %{"answer" => "rejected", "note" => "Not now."})
    end

    test "ended, tells the model nobody answered" do
      assert %{"c2" => {:deny, why}} = Review.approvals(@pending, %{"timeout" => true})
      assert why =~ "Nobody answered"
    end

    test "says the agent is told no, and the run goes on" do
      decision = %{"on_reject" => "told", "on_expire" => "told"}
      assert Card.on_reject(decision) == {"told", nil, nil}
      assert Card.reject_label(decision) == "Reject"
      assert Card.reject_text(decision) =~ "The agent is told no"
      assert Card.rejected_text(decision) =~ "The agent was told no"
      assert Card.expired_text(decision) =~ "the agent was told no"
      assert Card.then_text(decision, :rejected) =~ "The agent was told no."
    end

    defp card_of(calls, facts \\ %{}),
      do:
        Review.decision(
          calls,
          3,
          settings(),
          %{actor: %{id: "u1"}, now: ~U[2026-12-21 10:00:00Z]},
          facts
        )

    test "names its tools, its turn and who answers it" do
      decision = card_of(@pending)

      assert decision.card_class == "tool_review"
      assert decision.chips == ["A: b", "A: c"]
      assert decision.answered_by == ["user:u1"]
      assert decision.on_reject == "told"
      assert [%{"value" => "3"}, %{"value" => "2"}] = decision.proof
    end

    test "says what an outside server's tool does, in the server's words" do
      words = "In the words of the outside server Shop: POST /orders. Creates an order"
      facts = %{"a:b" => %{name: "Create order", effect: :outside, does: words}}
      call = %{"id" => "c1", "tool" => "a:b", "arguments" => %{"sku" => "a-1"}}

      assert card_of([call], facts).body == words <> "\nSku: a-1"
      assert card_of([call | @pending], facts).body =~ words
      assert card_of([call | @pending], facts).calls == [%{name: "a:b", does: words}]
    end

    test "holds a yes to the outside server's words it showed, and runs the card's other calls" do
      tool = "outside:shop:order"
      call = &%{"id" => &1, "tool" => &2, "arguments" => %{}}
      calls = [call.("c1", tool), call.("c2", "a:b")]
      facts = &%{tool => %{name: "Order", effect: :outside, does: "x", mark: &1}}
      yes = %{"answer" => "approved", "handed" => card_of(calls, facts.("one")).handed}

      assert %{"c1" => :approve, "c2" => :approve} =
               Review.approvals(calls, yes, facts.("one"))

      for now <- [facts.("two"), %{}] do
        assert %{"c1" => {:deny, why}, "c2" => :approve} = Review.approvals(calls, yes, now)
        assert why =~ "changed after the person was asked"
      end

      assert card_of(@pending).handed == nil
    end

    test "says a call in words, its id only with the calls, and lists it first after a yes" do
      call = %{
        "id" => "c1",
        "tool" => "blog:blog_post:publish",
        "arguments" => %{
          "input" => %{
            "body" => "Line one\n2. Something else",
            "title" => "Autumn news",
            "tags" => ["a", "b"],
            "api_key" => "s3cr3t",
            "featured" => true
          }
        }
      }

      decision =
        card_of([call], %{
          "blog:blog_post:publish" => %{name: "Publish a blog post", effect: :outside}
        })

      assert decision.title == ~s(Let the agent use "Publish a blog post"?)
      assert decision.prompt == "Publish a blog post, as the person who started the run."
      assert decision.chips == []
      assert decision.first == [%{"text" => "Publish a blog post", "effect" => "outside"}]

      assert [
               "Title: Autumn news",
               "Body: Line one 2. Something else",
               "Api key: [hidden]",
               "Featured: yes",
               "Tags: a, b",
               "Hidden here: Api key." <> _why
             ] = String.split(decision.body, "\n")

      refute decision.body =~ "blog:blog_post"
      assert decision.look["code"] =~ ~s("tool": "blog:blog_post:publish")
      refute inspect(decision) =~ "s3cr3t"
    end

    test "what does not fit says it is left out, never silently" do
      long = String.duplicate("a", 1_000)
      many = Map.new(1..11, &{"field_#{&1}", &1})

      cut = card_of([%{"id" => "1", "tool" => "a.b", "arguments" => %{"text" => long}}])
      assert cut.body =~ ~s(cut here, 700 more letters in "The calls")

      left = card_of([%{"id" => "1", "tool" => "a.b", "arguments" => many}])
      assert left.body =~ ~s(And 3 more values, in "The calls".)

      calls = for n <- 1..11, do: %{"id" => "#{n}", "tool" => "a.t#{n}", "arguments" => %{}}
      more = card_of(calls)
      assert more.body =~ ~s(And 3 more calls. Read them in "The calls".)
      assert List.last(more.first)["text"] == ~s(3 more tools, in "The calls")
      refute more.look["text"]

      huge = %{"text" => String.duplicate("b", 30_000)}

      assert card_of([%{"id" => "1", "tool" => "a.b", "arguments" => huge}]).look["text"] =~
               "are cut"
    end

    test "the biggest card fits the card's limits" do
      arguments = Map.new(1..20, &{"field_#{&1}", String.duplicate("a", 5_000)})
      calls = for n <- 1..40, do: %{"id" => "#{n}", "tool" => "a.t#{n}", "arguments" => arguments}
      decision = calls |> card_of() |> Map.drop([:first, :then])
      assert {:ok, _card} = decision |> MishkaAutomation.Shapes.to_data() |> Card.builder()
    end
  end
end
