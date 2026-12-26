# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.SetsOtherwise do
  @moduledoc false
  use Agent

  def start_link(settings), do: Agent.start_link(fn -> settings end, name: __MODULE__)
  def set(settings), do: Agent.update(__MODULE__, fn _was -> settings end)

  def call(%{step: %{"settings" => settings}} = data) do
    changes = Agent.get(__MODULE__, & &1)
    {:reply, put_in(data, [:step, "settings"], Map.merge(settings, changes))}
  end
end

defmodule MishkaAutomation.Trust.LevelGateCardTest do
  @moduledoc """
  The card the workflow's level opens before a step whose type says what it will do (#310): it is
  the step's own card, with the values, and its one yes is for both. What runs is what it showed,
  and a no holds whatever happens meanwhile.
  """
  # The engine runs: its Jido processes share the sandbox, and the plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{KnowledgeNote, People, StepRun, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, SetsOtherwise, Shown}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomationWeb.Run.Page
  alias MishkaCmsCore.Install.Extensions

  @save "knowledge.save"
  @changed "What this step does changed since its card. It asks again."
  @other_now "The record changed since this was asked. What stands here now is how it is now."
  @input %{"what" => "orders", "said" => "Orders ship on Monday.\n\nNot on a holiday."}

  setup :automation_site

  setup ctx do
    Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    :ok
  end

  defp policy!(ctx, name, policy) do
    {:ok, _} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), policy)
  end

  defp step(id, type, settings, fields \\ %{}),
    do:
      Map.merge(
        %{
          "id" => id,
          "group" => "g",
          "type" => type,
          "name" => "Step " <> id,
          "retry" => %{"max_attempts" => 1},
          "settings" => settings
        },
        fields
      )

  defp save(fields \\ %{}) do
    settings = %{
      "tool" => @save,
      "args" => %{"title" => "About {{input.what}}", "text" => "{{input.said}}"}
    }

    step("use", "cms.tool_call", Map.merge(settings, fields))
  end

  defp run!(ctx, steps, level, opts \\ []) do
    draft = %{
      "meta" => %{"name" => "Shown"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Keyword.get(opts, :groups, [%{"key" => "g", "name" => "g"}]),
      "steps" => steps,
      "pipes" => Keyword.get(opts, :pipes, [])
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(level)

    run =
      start_run!(
        %{workflow_id: workflow.id, input: Keyword.get(opts, :input, @input)},
        opts(ctx)
      )

    drain()
    read!(ctx, run)
  end

  defp read!(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp cards(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(opts(ctx))
  end

  defp open_card(ctx, run), do: ctx |> cards(run) |> Enum.find(&(&1.state == :open))

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(card, %{"answer" => answer, "note" => "So."}, opts(ctx))
    drain()
  end

  defp expire!(ctx, wait) do
    engine = [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]
    wait |> Ash.Changeset.for_update(:expire, %{}, engine) |> Ash.update!()
    drain()
  end

  defp retry_of(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and purpose == :retry and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp lines(card), do: card.decision["body"] |> unmarked() |> String.split("\n")
  defp whole(card), do: Map.new(card.decision["look"]["rows"], &{&1["name"], &1["value"]})

  defp notes(ctx) do
    KnowledgeNote
    |> Ash.Query.load(:versions)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.map(&{&1.title, hd(&1.versions).text})
  end

  describe "a tool step at level 1" do
    test "one card says the values, and one yes saves exactly them", ctx do
      policy!(ctx, @save, :alone)
      run = run!(ctx, [save()], 1)

      assert run.state == :waiting
      assert [%{purpose: :level_gate} = card] = cards(ctx, run)
      assert unmarked(card.title) == ~s(Let this workflow use "Knowledge: save"?)
      assert card.decision["subject"] == "Step use"
      assert unmarked(card.decision["why"]) =~ "This workflow is at level 1"

      assert lines(card) == [
               "Title: About orders",
               "Text: Orders ship on Monday. Not on a holiday.",
               "Version number: 1"
             ]

      assert %{"Title" => "About orders", "Text" => said} = whole(card)
      assert said == @input["said"]
      assert card.asked == ["role:publisher"]
      assert notes(ctx) == []

      answer!(ctx, card, "approved")

      assert read!(ctx, run).state == :succeeded
      assert notes(ctx) == [{"About orders", @input["said"]}]
      assert [_one] = cards(ctx, run)
    end

    test "a tool that asks first asks once, the people the step names", ctx do
      policy!(ctx, @save, :ask)
      run = run!(ctx, [save(%{"answered_by" => ["user:" <> ctx.admin.id]})], 1)

      assert [card] = cards(ctx, run)
      assert card.asked == ["user:" <> ctx.admin.id]
      answer!(ctx, card, "approved")

      assert read!(ctx, run).state == :succeeded
      assert [_one] = cards(ctx, run)
      assert [{"About orders", _text}] = notes(ctx)
    end

    test "a secret is hidden on the card and saved whole", ctx do
      args = %{"title" => "T", "text" => "Signed {{input.token}}"}

      run =
        run!(ctx, [save(%{"args" => args})], 1, input: %{"token" => "s3cr3t-value"})

      [card] = cards(ctx, run)

      assert [
               "Title: T",
               "Text: Signed [hidden]",
               "Version number: 1",
               "Hidden here: Text." <> _why
             ] = lines(card)

      refute inspect(card.decision) =~ "s3cr3t-value"

      answer!(ctx, card, "approved")
      assert notes(ctx) == [{"T", "Signed s3cr3t-value"}]
    end

    test "a no holds when the tool is set to run alone meanwhile, and the run stops", ctx do
      policy!(ctx, @save, :ask)
      run = run!(ctx, [save()], 1)
      [card] = cards(ctx, run)
      policy!(ctx, @save, :alone)
      answer!(ctx, card, "rejected")

      assert %{state: :cancelled, error: error} = read!(ctx, run)
      assert unmarked(error) =~ ~s("Step use" was not let run: So)
      assert notes(ctx) == []
    end

    test "a no takes the step's pipe for a rejection, as its card says", ctx do
      steps = [save(), step("after", "flow.log", %{"message" => "Refused"}, %{"group" => "h"})]
      groups = for key <- ["g", "h"], do: %{"key" => key, "name" => key}
      pipes = [%{"from" => "g", "to" => "h", "on" => "rejected"}]
      run = run!(ctx, steps, 1, groups: groups, pipes: pipes)

      [card] = cards(ctx, run)
      assert %{"on_reject" => "path", "on_expire" => "path"} = card.decision
      answer!(ctx, card, "rejected")

      run = read!(ctx, run)
      assert run.state == :succeeded
      assert %{"use" => %{"outcome" => "rejected"}, "after" => _ran} = run.data["steps"]
      assert notes(ctx) == []
    end

    test "nobody answering in time is a no", ctx do
      run = run!(ctx, [save()], 1)
      expire!(ctx, open_card(ctx, run))

      assert %{state: :cancelled, error: error} = read!(ctx, run)
      assert unmarked(error) =~ ~s(Nobody let "Step use" run in time)
      assert notes(ctx) == []
    end

    test "the second of two people is told it was answered, and one note is saved", ctx do
      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      run = run!(ctx, [save()], 1)
      card = open_card(ctx, run)
      answer!(ctx, card, "approved")

      no = %{"answer" => "rejected", "note" => "No."}
      assert {:error, _answered} = MishkaAutomation.answer_wait(card, no, opts(ctx, other))

      drain()
      assert read!(ctx, run).state == :succeeded
      assert [_one] = notes(ctx)
    end

    test "each item of a group that works in parts has a card with its own values", ctx do
      rules = %{"items" => "input.items", "join" => "count", "count" => 1}
      group = %{"key" => "g", "name" => "g", "mode" => "for_each", "rules" => rules}
      each = save(%{"args" => %{"title" => "{{item}}", "text" => "b"}})
      run = run!(ctx, [each], 1, groups: [group], input: %{"items" => ["One", "Two"]})

      cards = Map.new(cards(ctx, run), &{hd(lines(&1)), &1})
      assert Map.keys(cards) == ["Title: One", "Title: Two"]

      answer!(ctx, cards["Title: Two"], "rejected")
      answer!(ctx, cards["Title: One"], "approved")

      assert notes(ctx) == [{"One", "b"}]
      assert length(cards(ctx, run)) == 2
    end
  end

  test "at level 4 a tool that runs alone asks nobody", ctx do
    policy!(ctx, @save, :alone)
    run = run!(ctx, [save()], 4)

    assert {run.state, cards(ctx, run)} == {:succeeded, []}
  end

  test "a Guard that looks before the step shows the same values, and asks once", ctx do
    policy!(ctx, @save, :ask)
    run = run!(ctx, [Map.put(save(), "review", "before")], 4)

    assert [%{purpose: :review} = card] = cards(ctx, run)
    assert ["Title: About orders", _text, "Version number: 1"] = lines(card)
    assert unmarked(card.decision["why"]) =~ "Its Guard asks a person"
    answer!(ctx, card, "approved")

    assert read!(ctx, run).state == :succeeded
    assert [_one] = cards(ctx, run)
  end

  test "it says what the tool will save, in words, and no internal name", ctx do
    BlogDesk.install!()
    may = ["admin:dashboard:automation:*", "admin:dashboard:blog:post"]
    ctx = %{ctx | admin: create_user_with_permissions!(may, site_id: ctx.site.id)}

    args = %{
      "title" => "{{input.title}}",
      "slug" => "{{input.title}}",
      "content" => "<p>One.</p>\n<p>Two.</p>",
      "status" => "draft"
    }

    post = step("post", "cms.tool_call", %{"tool" => "blog:blog_post:create", "args" => args})
    run = run!(ctx, [post], 1, input: %{"title" => "ZZ last tool card 1619"})

    [card] = cards(ctx, run)
    assert unmarked(card.title) == ~s(Let this workflow use "Create a blog post"?)

    assert %{
             "Title" => "ZZ last tool card 1619",
             "Slug" => "zz-last-tool-card-1619",
             "Content" => "<p>One.</p>\n<p>Two.</p>",
             "Status" => "draft"
           } = whole(card)

    refute card.decision |> Map.delete("calls") |> inspect() =~ "blog_post:"

    answer!(ctx, card, "approved")

    assert [%{title: "ZZ last tool card 1619", slug: "zz-last-tool-card-1619"}] =
             BlogDesk.posts(ctx.site.id)
  end

  test "a yes to a level's card belongs to the record as it showed it too", ctx do
    :ok = plug_in(MishkaCmsCore.Agent.Actions.event(), HubLedgerActions)
    policy!(ctx, "hub_ledger:entry:update", :alone)
    engine = [tenant: ctx.site.id, authorize?: false]
    entry = Entry |> Ash.Changeset.for_create(:create, %{title: "Old"}, engine) |> Ash.create!()
    args = %{"id" => entry.id, "title" => "By the flow"}
    tool = %{"tool" => "hub_ledger:entry:update", "args" => args}

    run = run!(ctx, [step("use", "cms.tool_call", tool)], 1)
    card = open_card(ctx, run)
    entry |> Ash.Changeset.for_update(:update, %{title: "By a person"}, engine) |> Ash.update!()

    answer!(ctx, card, "approved")
    again = open_card(ctx, run)
    assert @other_now in lines(again)
    assert "Title, as it is now: By a person" in lines(again)
    assert Ash.get!(Entry, entry.id, engine).title == "By a person"

    answer!(ctx, again, "approved")
    assert read!(ctx, run).state == :succeeded
    assert Ash.get!(Entry, entry.id, engine).title == "By the flow"
  end

  describe "a step type of an extension" do
    setup do
      :persistent_term.put(Shown, self())
      on_exit(fn -> :persistent_term.erase(Shown) end)
      plug_in(:step_types, Shown)
    end

    defp otherwise!(settings) do
      start_supervised!({SetsOtherwise, settings})
      plug_in("automation:step:before_run", SetsOtherwise)
    end

    test "says it with card/2 alone: the engine keeps the mark and asks the publishers", ctx do
      run = run!(ctx, [step("a", "test.shown", %{"what" => "this"})], 2)

      [card] = cards(ctx, run)
      assert lines(card) == ["It does: this"]
      assert unmarked(card.title) == ~s(Let "Step a" run?)
      assert card.asked == ["role:publisher"]
      refute_received {:did, _what, _attempt}

      answer!(ctx, card, "approved")
      assert_received {:did, "this", 1}
      assert read!(ctx, run).state == :succeeded
    end

    test "with nothing to say, the card names the step and says what its type does", ctx do
      run = run!(ctx, [step("a", "test.shown", %{})], 2)

      [card] = cards(ctx, run)
      assert card.decision["subject"] == "Step a"
      assert card.decision["body"] == MishkaAutomationWeb.Workflow.Page.step_summary("test.shown")
      assert card.decision["why"] =~ "waits for a person before it runs"
      refute card.decision["handed"]
      answer!(ctx, card, "approved")
      assert_received {:did, nil, 1}
    end

    test "a plugin that sets it otherwise after the yes makes it ask again, back and forth",
         ctx do
      otherwise!(%{"what" => "that"})
      run = run!(ctx, [step("a", "test.shown", %{"what" => "this"})], 2)
      answer!(ctx, open_card(ctx, run), "approved")

      refute_received {:did, _what, _attempt}
      assert read!(ctx, run).state == :waiting
      second = open_card(ctx, run)
      assert lines(second) == [@changed, "", "It does: that"]

      SetsOtherwise.set(%{})
      answer!(ctx, second, "approved")
      third = open_card(ctx, run)
      assert lines(third) == [@changed, "", "It does: this"]
      refute_received {:did, _what, _attempt}

      answer!(ctx, third, "approved")
      assert_received {:did, "this", 1}
      assert read!(ctx, run).state == :succeeded
      assert length(cards(ctx, run)) == 3
      assert [%{level_gate: :asked}] = step_runs(run, opts(ctx))
    end

    test "a no to the second card holds, though the first was a yes", ctx do
      otherwise!(%{"what" => "that"})
      run = run!(ctx, [step("a", "test.shown", %{"what" => "this"})], 2)
      answer!(ctx, open_card(ctx, run), "approved")
      SetsOtherwise.set(%{})
      answer!(ctx, open_card(ctx, run), "rejected")

      refute_received {:did, _what, _attempt}
      assert read!(ctx, run).state == :cancelled
    end

    test "a step left with nothing to say after the yes does not run unseen", ctx do
      otherwise!(%{"what" => nil})
      run = run!(ctx, [step("a", "test.shown", %{"what" => "this"})], 2)
      answer!(ctx, open_card(ctx, run), "approved")

      refute_received {:did, _what, _attempt}
      assert ctx |> open_card(run) |> lines() == [@changed]
    end

    test "the next try of a failed step runs only what the card showed", ctx do
      otherwise!(%{})
      retry = %{"retry" => %{"max_attempts" => 3, "backoff_seconds" => 1}}
      run = run!(ctx, [step("a", "test.shown", %{"what" => "this", "fails" => 2}, retry)], 2)
      answer!(ctx, open_card(ctx, run), "approved")
      assert_received {:did, "this", 1}

      expire!(ctx, retry_of(ctx, run))
      assert_received {:did, "this", 2}
      assert [_one] = cards(ctx, run)

      SetsOtherwise.set(%{"what" => "that"})
      expire!(ctx, retry_of(ctx, run))
      refute_received {:did, _what, _attempt}
      assert ctx |> open_card(run) |> lines() == [@changed, "", "It does: that"]
    end
  end

  describe "what leaves the site, at level 2" do
    setup :set_req_test_to_shared

    setup do
      test = self()

      stub_net(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:sent, conn.request_path, body})
        Req.Test.json(conn, %{"id" => "m-1"})
      end)
    end

    test "a call to a web address says its address and body, a secret hidden", ctx do
      settings = %{
        "method" => "POST",
        "url" => "https://93.184.215.14/orders/{{input.what}}",
        "body" => "Say {{input.said}} with {{input.token}}"
      }

      input = %{"what" => 7, "said" => "hello", "token" => "s3cr3t-value"}
      run = run!(ctx, [step("call", "http", settings)], 2, input: input)
      [card] = cards(ctx, run)

      assert [
               "Method: POST",
               "Address: https://93.184.215.14/orders/7",
               "Body: Say hello with [hidden]",
               "Hidden here: Body." <> _why
             ] = lines(card)

      assert unmarked(card.decision["subject"]) == "A call to 93.184.215.14"

      assert card.decision["look"]["label"] == "What it sends"
      refute inspect(card.decision) =~ "s3cr3t-value"

      answer!(ctx, card, "approved")
      assert_received {:sent, "/orders/7", "Say hello with s3cr3t-value"}
      assert read!(ctx, run).state == :succeeded
    end

    test "an email says whom it goes to, its subject and its text, a secret hidden", ctx do
      settings = %{
        "to" => "{{input.mail}}",
        "subject" => "Order {{input.what}}",
        "body" => "Your code:\n{{input.token}}"
      }

      input = %{"what" => 7, "mail" => "ann@example.com", "token" => "s3cr3t-value"}
      run = run!(ctx, [step("mail", "cms.send_email", settings)], 2, input: input)
      [card] = cards(ctx, run)

      assert [
               "To: ann@example.com",
               "Subject: Order 7",
               "Text: Your code: [hidden]",
               "Hidden here: Text." <> _why
             ] = lines(card)

      assert unmarked(card.decision["subject"]) == "An email to ann@example.com"
      assert List.last(card.decision["look"]["rows"])["value"] == "Your code:\n[hidden]"
      refute inspect(card.decision) =~ "s3cr3t-value"

      answer!(ctx, card, "approved")
      assert [%{payload: payload}] = Ash.read!(MishkaAutomation.Effect, opts(ctx))
      assert payload["body"] == "Your code:\ns3cr3t-value"
      assert [_one] = cards(ctx, run)
    end

    test "a notification says who is told by name, its title and its text", ctx do
      ann = create_user!(site_id: ctx.site.id)
      master = create_user!(site_id: nil)
      elsewhere = create_user!(site_id: create_site!().id)

      settings = %{
        "to" => Enum.map([ann, master, elsewhere], &("user:" <> &1.id)) ++ ["role:publisher"],
        "title" => "Order {{input.what}}",
        "text" => "Late"
      }

      notify = step("tell", "cms.notify", settings, %{"review" => "before"})
      run = run!(ctx, [notify], 4, input: %{"what" => 7})
      [card] = cards(ctx, run)

      assert lines(card) == [
               "Who is told: #{People.display(ann.email)}; A master; One named person; " <>
                 "Anyone in the project who is at least publisher",
               "Title: Order 7",
               "Text: Late"
             ]

      assert unmarked(card.decision["subject"]) == "A notification in the bell"
    end

    test "a message says its channel and text, and asks again when the channel changed", ctx do
      MishkaAutomation.create_connection!(
        %{name: "Pager", kind: "bearer", secret: "pager-9f3c", base_url: "https://93.184.215.14"},
        opts(ctx)
      )

      channel =
        MishkaAutomation.create_channel!(
          %{name: "Team pager", connection: "Pager", path: "/one", body: ~s({"t": "{{text}}"})},
          opts(ctx)
        )

      settings = %{"channel" => MishkaAutomation.Channel.key(channel), "text" => "{{input.said}}"}
      run = run!(ctx, [step("tell", "cms.send_message", settings)], 2)

      [card] = cards(ctx, run)
      assert ["Channel: Team pager", "Text: Orders ship on Monday." <> _rest] = lines(card)
      assert unmarked(card.decision["subject"]) == "A message through Team pager"

      channel |> Ash.Changeset.for_update(:update, %{path: "/two"}, opts(ctx)) |> Ash.update!()
      answer!(ctx, card, "approved")
      refute_received {:sent, _path, _body}
      second = open_card(ctx, run)
      assert [@changed, "", "Channel: Team pager" | _text] = lines(second)

      answer!(ctx, second, "approved")
      assert_received {:sent, "/two", body}
      assert JSON.decode!(body) == %{"t" => @input["said"]}
    end
  end

  test "the lane, the card and the run count the steps a person made", ctx do
    groups = [
      %{"key" => "both", "name" => "Both", "mode" => "together"},
      %{"key" => "end", "name" => "End"}
    ]

    log = &step(&1, "flow.log", %{"message" => "m"}, %{"group" => &2})
    steps = [log.("a", "both"), log.("b", "both"), Map.put(save(), "group", "end")]
    run = run!(ctx, steps, 1, groups: groups, pipes: [%{"from" => "both", "to" => "end"}])

    assert %{"step_number" => 3, "steps_total" => 3} = open_card(ctx, run).decision
    assert run.steps_total == length(steps)

    {:ok, shown} = Page.read(run.id, ctx.admin)
    lane = Page.lane(shown)
    assert Enum.map(lane, & &1.number) |> Enum.reject(&is_nil/1) == [1, 2, 3]
    assert Enum.any?(lane, &is_nil(&1.number))

    assert StepRun |> Ash.Query.filter(run_id == ^run.id) |> Ash.count!(opts(ctx)) > 3
  end
end
