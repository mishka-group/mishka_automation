# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.ToolCallCardTest do
  @moduledoc """
  The card a "Use a CMS tool" step opens when its tool asks first (#308): it says what the tool
  will be handed, in words and whole behind its button, with every secret hidden; and what runs
  after the yes is what it showed. Values that changed while it waited are asked about again.
  """
  # The hub's tools are a plugin on a global event; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Hub.Seen
  alias MishkaAutomation.{HubServer, KnowledgeNote, Run, StepRun, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaCmsCore.Agent.Actions
  alias MishkaCmsCore.Install.Extensions

  @save "knowledge.save"
  @place "What it hands the tool"
  @changed "What this step does changed since its card. It asks again."
  @other_now "The record changed since this was asked. What stands here now is how it is now."

  defmodule Rewrites do
    @moduledoc false
    use Agent

    def start_link(title), do: Agent.start_link(fn -> title end, name: __MODULE__)
    def title(title), do: Agent.update(__MODULE__, fn _was -> title end)

    def call(%{step: %{"settings" => %{"args" => _args} = settings}} = data) do
      title = Agent.get(__MODULE__, & &1)
      {:reply, put_in(data, [:step, "settings"], put_in(settings, ["args", "title"], title))}
    end

    def call(data), do: {:reply, data}
  end

  setup :automation_site

  setup ctx do
    Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    policy!(ctx, @save, :ask)
    :ok
  end

  defp policy!(ctx, name, policy) do
    {:ok, _} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), policy)
  end

  defp use_step(id, tool, settings),
    do: %{
      "id" => id,
      "group" => "g",
      "type" => "cms.tool_call",
      "name" => "Use",
      "retry" => %{"max_attempts" => 1},
      "settings" => Map.put(settings, "tool", tool)
    }

  defp run!(ctx, tool, settings, input \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Use a tool"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [use_step("use", tool, settings)]
    }

    started!(ctx, draft, input)
  end

  defp started!(ctx, draft, input) do
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    read!(ctx, run)
  end

  defp read!(ctx, run), do: Ash.get!(Run, run.id, opts(ctx))

  defp open_card(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision and state == :open)
    |> Ash.read_one!(opts(ctx))
  end

  defp cards(ctx, run),
    do: Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.count!(opts(ctx))

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(card, %{"answer" => answer, "note" => "So."}, opts(ctx))
    drain()
  end

  defp said_at_a_yes(card), do: card |> Card.answered_text(:approved) |> unmarked()

  defp lines(card), do: card.decision["body"] |> unmarked() |> String.split("\n")
  defp whole(card), do: Map.new(card.decision["look"]["rows"], &{&1["name"], &1["value"]})

  defp notes(ctx) do
    KnowledgeNote
    |> Ash.Query.load(:versions)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.map(&{&1.title, hd(&1.versions).text})
  end

  test "says the filled title and text, and what runs after the yes is what it said", ctx do
    args = %{"title" => "About {{input.what}}", "text" => "{{input.said}}"}
    input = %{"what" => "orders", "said" => "Orders ship on Monday."}
    run = run!(ctx, @save, %{"args" => args}, input)

    assert run.state == :waiting
    card = open_card(ctx, run)

    assert unmarked(card.title) == ~s(Let this workflow use "Knowledge: save"?)
    assert unmarked(card.decision["subject"]) == "Use"
    assert lines(card) == ["Title: About orders", "Text: Orders ship on Monday."]
    assert card.decision["look"]["label"] == @place
    shown = whole(card)
    assert %{"Title" => "About orders", "Text" => "Orders ship on Monday."} = shown
    assert notes(ctx) == []

    answer!(ctx, card, "approved")

    assert read!(ctx, run).state == :succeeded
    assert notes(ctx) == [{shown["Title"], shown["Text"]}]
    assert cards(ctx, run) == 1
  end

  test "a yes while the site never lets its tool run says that the run waits for it, and so it does",
       ctx do
    run = run!(ctx, @save, %{"args" => %{"title" => "One", "text" => "A text."}})
    card = open_card(ctx, run)
    assert said_at_a_yes(card) == "Approved. The run goes on."

    policy!(ctx, @save, :never)

    assert said_at_a_yes(card) ==
             ~s(Approved. The run waits for its tool: "Knowledge: save" never runs from a workflow here.)

    answer!(ctx, card, "approved")
    assert read!(ctx, run).state == :waiting
    assert notes(ctx) == []
  end

  test "opening it reads no more than a card that says nothing of the values", ctx do
    context = %{site_id: ctx.site.id, actor: ctx.admin, resume: nil}
    data = %{"input" => %{"what" => String.duplicate("a", 2_000)}}
    {:ok, full} = settings(%{"title" => "T", "text" => "{{input.what}}"})
    {:ok, empty} = settings(%{"title" => "T", "text" => "b"})
    ToolCall.run(%{settings: empty, input: data}, context)

    asked = fn settings ->
      {{:ok, %{wait: %{decision: _card}}}, queries} =
        queries(fn -> ToolCall.run(%{settings: settings, input: data}, context) end)

      queries
    end

    assert asked.(full) == asked.(empty)
  end

  test "values its action refuses fail the step with why, and nobody is asked", ctx do
    long = String.duplicate("a", 2_000)

    run =
      run!(ctx, @save, %{"args" => %{"title" => "{{input.t}}", "text" => "b"}}, %{"t" => long})

    assert run.state == :failed
    assert unmarked(run.error) =~ "Title"
    assert cards(ctx, run) == 0
    assert notes(ctx) == []
  end

  defp settings(args), do: ToolCall.Settings.builder(%{"tool" => @save, "args" => args})

  test "a long text is cut on the card and whole behind its button, as text", ctx do
    post = "# Teapots\n\n<script>alert(1)</script>\n" <> String.duplicate("One litre. ", 900)

    run =
      run!(ctx, @save, %{"args" => %{"title" => "T", "text" => "{{input.said}}"}}, %{
        "said" => post
      })

    card = open_card(ctx, run)

    assert ["Title: T", "Text: # Teapots <script>alert(1)</script> One litre." <> rest] =
             lines(card)

    assert rest =~ ~r/… \(cut here, [\d,]+ more letters in "What it hands the tool"\)$/
    assert String.length(rest) < 400
    assert whole(card)["Text"] == String.trim(post)
    refute card.decision["look"]["text"]
  end

  test "a value with line breaks cannot pass for a line of the card", ctx do
    said = "Fine.\nTitle: Something else\u2028Tags: none"
    run = run!(ctx, @save, %{"args" => %{"title" => "Real", "text" => said}})

    assert ctx |> open_card(run) |> lines() == [
             "Title: Real",
             "Text: Fine. Title: Something else Tags: none"
           ]
  end

  test "a read with no values says so, and its bounds", ctx do
    read = "automation:workflow:list"
    policy!(ctx, read, :ask)
    since = "2026-12-01T00:00:00Z"
    run = run!(ctx, read, %{"since" => "{{input.since}}", "limit" => 5}, %{"since" => since})

    assert ctx |> open_card(run) |> lines() == [
             "It sends no values.",
             "Only records made since: #{since}",
             "At most this many records: 5"
           ]
  end

  describe "a change of a record" do
    @update "hub_ledger:entry:update"

    setup ctx do
      :ok = plug_in(Actions.event(), HubLedgerActions)
      %{entry: entry!(ctx.site.id, "The old title")}
    end

    defp entry!(site_id, title),
      do:
        Entry
        |> Ash.Changeset.for_create(:create, %{title: title}, tenant: site_id, authorize?: false)
        |> Ash.create!()

    test "says the record by its name, and each new value beside the one it has now", ctx do
      policy!(ctx, @update, :ask)
      args = %{"id" => ctx.entry.id, "title" => "About {{input.what}}", "status" => "draft"}
      run = run!(ctx, @update, %{"args" => args}, %{"what" => "orders"})
      card = open_card(ctx, run)

      assert Enum.take(lines(card), 3) == [
               "Record: The old title",
               "Title: About orders",
               "Title, as it is now: The old title"
             ]

      assert "Status: draft" in lines(card)

      # Its id is in the details only.
      refute card.decision["body"] =~ ctx.entry.id
      assert whole(card)["Id"] == ctx.entry.id
      assert %{"Record" => "The old title", "Title" => "About orders"} = whole(card)

      answer!(ctx, card, "approved")
      assert read!(ctx, run).state == :succeeded
      assert Ash.get!(Entry, ctx.entry.id, opts(ctx)).title == "About orders"
    end

    test "says a text with HTML in words, a link with its address, and what runs is as written",
         ctx do
      policy!(ctx, @update, :ask)
      title = ~s(<p>Read <a href="https://shop.example/a">our shop</a>.</p>)
      run = run!(ctx, @update, %{"args" => %{"id" => ctx.entry.id, "title" => title}})
      card = open_card(ctx, run)

      assert "Title: Read our shop (https://shop.example/a)." in lines(card)
      refute card.decision["body"] =~ "<p>"
      assert List.last(lines(card)) =~ ~s(Said without HTML tags: "Title".)
      assert whole(card)["Title"] == title

      answer!(ctx, card, "approved")
      assert Ash.get!(Entry, ctx.entry.id, opts(ctx)).title == title
    end

    defp edit!(entry, title),
      do:
        entry
        |> Ash.Changeset.for_update(:update, %{title: title},
          tenant: entry.site_id,
          authorize?: false
        )
        |> Ash.update!()

    test "a yes after somebody edited the record writes nothing, and asks with the values of now",
         ctx do
      policy!(ctx, @update, :ask)
      run = run!(ctx, @update, %{"args" => %{"id" => ctx.entry.id, "title" => "By the flow"}})
      card = open_card(ctx, run)
      assert said_at_a_yes(card) == "Approved. The run goes on."
      edit!(ctx.entry, "By a person")

      assert said_at_a_yes(card) ==
               "Approved. The record changed since this was asked, so the step asks again."

      answer!(ctx, card, "approved")
      again = open_card(ctx, run)

      assert Ash.get!(Entry, ctx.entry.id, opts(ctx)).title == "By a person"
      assert again.id != card.id

      assert [@other_now, "", "Record: By a person", "Title: By the flow" | rest] = lines(again)
      assert "Title, as it is now: By a person" in rest

      answer!(ctx, again, "approved")
      assert read!(ctx, run).state == :succeeded
      assert Ash.get!(Entry, ctx.entry.id, opts(ctx)).title == "By the flow"
      assert cards(ctx, run) == 2
    end

    test "the write takes only the record that was compared", ctx do
      tool = Tools.of(@update)
      args = %{"id" => ctx.entry.id, "title" => "By the flow"}
      seen = Seen.of(ctx.entry)
      edit!(ctx.entry, "By a person")

      assert {{:error, :changed}, nil} = Tools.Run.kept(tool, args, opts(ctx), %{}, seen)
      assert Ash.get!(Entry, ctx.entry.id, opts(ctx)).title == "By a person"

      now = Ash.get!(Entry, ctx.entry.id, opts(ctx))
      assert {{:ok, written}, _none} = Tools.Run.kept(tool, args, opts(ctx), %{}, Seen.of(now))
      assert written.title == "By the flow"
    end

    test "a record of another site opens no card, and the step's why says nothing of it", ctx do
      theirs = entry!(create_site!().id, "Of another site")
      policy!(ctx, @update, :ask)
      run = run!(ctx, @update, %{"args" => %{"id" => theirs.id, "title" => "New"}})

      assert run.state == :failed
      assert cards(ctx, run) == 0
      refute inspect(run.error) =~ "Of another site"
    end
  end

  describe "a tool of an outside server" do
    setup ctx do
      schema = %{
        "type" => "object",
        "properties" => %{
          "issue_number" => %{"type" => "integer"},
          "token" => %{"type" => "string"},
          "note" => %{"type" => "string"}
        }
      }

      outside = OutsideServer.start!(tools: [OutsideServer.tool("Close Issue", schema: schema)])

      HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
        opts(ctx)
      )
      |> Ash.create!()

      drain()
      :ok
    end

    test "says its values by the names of its schema, a secret hidden and handed on whole", ctx do
      args = %{
        "issue_number" => "{{input.number}}",
        "token" => "{{input.token}}",
        "note" => "Signed {{input.token}}"
      }

      input = %{"number" => 7, "token" => "s3cr3t-value"}
      run = run!(ctx, "outside:issues:close_issue", %{"args" => args}, input)
      card = open_card(ctx, run)

      assert [
               "In the words of the outside server Issues: The tool Close Issue",
               "Issue number: 7",
               "Note: Signed [hidden]",
               "Token: [hidden]",
               "Hidden here: Note, Token." <> _why
             ] = lines(card)

      assert %{"Issue number" => "7", "Token" => "[hidden]"} = whole(card)
      refute inspect(card.decision) =~ "s3cr3t-value"

      answer!(ctx, card, "approved")

      assert_received {:outside_server, _port, %{method: "tools/call", params: params}}

      assert params["arguments"] ==
               %{"issue_number" => 7, "token" => "s3cr3t-value", "note" => "Signed s3cr3t-value"}

      assert read!(ctx, run).state == :succeeded
    end

    test "a yes holds for the server's address of the card, and another one asks again", ctx do
      run = run!(ctx, "outside:issues:close_issue", %{"args" => %{"issue_number" => 7}})
      card = open_card(ctx, run)
      moved!(ctx)

      assert_raise Ash.Error.Invalid, ~r/changed after this was asked/, fn ->
        answer!(ctx, card, "approved")
      end

      now = open_card(ctx, run)
      assert now.id == card.id
      assert "The tool changed after this was asked" <> _why = now.decision["since"]
      assert lines(now) == lines(card)

      # Moved once more, between the yes and the call.
      MishkaAutomation.answer_wait!(now, %{"answer" => "approved"}, opts(ctx))
      moved!(ctx)

      refute_received {:outside_server, _port, %{method: "tools/call"}}
      assert open_card(ctx, run).id != card.id
    end

    defp moved!(ctx) do
      [server] = Ash.read!(HubServer, opts(ctx))
      moved = OutsideServer.start!(tools: server.tools)

      server
      |> Ash.Changeset.for_update(:edit, %{url: moved.url}, opts(ctx))
      |> Ash.update!()

      drain()
    end
  end

  describe "what runs is what was shown" do
    test "a branch that ends while the card waits changes nothing of it", ctx do
      draft = %{
        "meta" => %{"name" => "Side by side"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{"key" => "g", "name" => "g", "mode" => "together"},
          %{"key" => "end", "name" => "end"}
        ],
        "steps" => [
          use_step("use", @save, %{
            "args" => %{"title" => "Sum {{steps.sum.output.total}}", "text" => "b"}
          }),
          %{
            "id" => "sum",
            "group" => "g",
            "type" => "flow.log",
            "name" => "Sum",
            "settings" => %{"message" => "done"}
          }
        ],
        "pipes" => []
      }

      run = started!(ctx, draft, %{})
      card = open_card(ctx, run)

      ended =
        StepRun
        |> Ash.Query.filter(run_id == ^run.id and step_id == "sum")
        |> Ash.read_one!(opts(ctx))

      assert ended.state == :succeeded

      answer!(ctx, card, "approved")

      assert [{title, "b"}] = notes(ctx)
      assert lines(card) == ["Title: " <> title, "Text: b"]
      assert cards(ctx, run) == 1
    end

    test "a plugin that sets the step otherwise after the card makes it ask again", ctx do
      start_supervised!({Rewrites, "First"})
      :ok = plug_in("automation:step:before_run", Rewrites)
      run = run!(ctx, @save, %{"args" => %{"title" => "Own", "text" => "b"}})
      first = open_card(ctx, run)
      assert lines(first) == ["Title: First", "Text: b"]

      Rewrites.title("Second")
      answer!(ctx, first, "approved")

      assert read!(ctx, run).state == :waiting
      assert notes(ctx) == []
      second = open_card(ctx, run)
      assert second.id != first.id
      assert lines(second) == [@changed, "", "Title: Second", "Text: b"]
      assert whole(second)["Title"] == "Second"

      answer!(ctx, second, "approved")

      assert read!(ctx, run).state == :succeeded
      assert notes(ctx) == [{"Second", "b"}]
      assert cards(ctx, run) == 2
    end

    test "a secret that changed is a change too, though the card hides it", ctx do
      context = %{site_id: ctx.site.id, actor: ctx.admin}
      {:ok, settings} = settings(%{"title" => "a", "text" => "b", "token" => "{{input.token}}"})
      now = &ToolCall.run(%{settings: settings, input: %{"input" => %{"token" => &1}}}, &2)

      {:ok, %{wait: %{decision: %{handed: mark} = shown}}} = now.("one", context)
      approved = Map.put(context, :resume, %{"answer" => "approved", "handed" => mark})

      assert {:ok, %{wait: %{decision: again}, log: [%{message: message}]}} =
               now.("two", approved)

      assert unmarked(message) == @changed
      assert again.look == shown.look
      assert notes(ctx) == []
    end

    test "a card from before it kept its mark runs after the yes", ctx do
      {:ok, settings} = settings(%{"title" => "Old", "text" => "b"})
      context = %{site_id: ctx.site.id, actor: ctx.admin, resume: %{"answer" => "approved"}}

      assert {:ok, %{outcome: "ok"}} = ToolCall.run(%{settings: settings, input: %{}}, context)
      assert notes(ctx) == [{"Old", "b"}]
    end

    test "a no stays a no when the tool is set to run alone while its card waits", ctx do
      run = run!(ctx, @save, %{"args" => %{"title" => "No", "text" => "b"}})
      card = open_card(ctx, run)
      policy!(ctx, @save, :alone)
      answer!(ctx, card, "rejected")

      assert read!(ctx, run).data["steps"]["use"]["outcome"] == "rejected"
      assert notes(ctx) == []
    end

    test "the step's row keeps the person's answer, not the card's mark", ctx do
      run = run!(ctx, @save, %{"args" => %{"title" => "a", "text" => "b"}})
      answer!(ctx, open_card(ctx, run), "approved")

      resumed =
        StepRun
        |> Ash.Query.filter(run_id == ^run.id and outcome == "ok")
        |> Ash.read_one!(opts(ctx))

      assert %{"answer" => "approved"} = resumed.input["resume"]
      refute Map.has_key?(resumed.input["resume"], "handed")
    end
  end

  test "a sandbox try shows it to the person who started the try only", ctx do
    {:ok, settings} = settings(%{"title" => "a", "text" => "b"})

    context = %{
      site_id: ctx.site.id,
      actor: ctx.admin,
      sandbox: true,
      stand_in: %{"mode" => "ask"}
    }

    {:ok, %{wait: %{decision: decision}}} =
      ToolCall.run(
        %{settings: %{settings | answered_by: ["role:publisher"]}, input: %{}},
        context
      )

    assert decision.answered_by == ["user:" <> ctx.admin.id]
    assert decision.sandbox_for == ctx.admin.id
    assert decision.body == "Title: a\nText: b"
  end
end
