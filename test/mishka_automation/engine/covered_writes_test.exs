# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.CoveredWritesTest.Marked do
  @moduledoc "The write of a \"Use a CMS tool\" step, its record's id marked as left to the whole."
  use MishkaAutomation.StepType,
    key: "test.marked_write",
    label: "Marked write",
    summary: "Lists the write of a tool with the id of its record aside.",
    kind: :tool,
    effect: :undoable,
    repeat: :keyed,
    outcomes: ["ok"]

  alias MishkaAutomation.StepType.ToolCall

  @impl MishkaAutomation.StepType
  def covered(_settings, %{data: %{"input" => input}} = context) do
    write = %{tool: "hub_ledger:entry:update", args: Map.take(input, ["id", "title"])}
    {:ok, settings} = ToolCall.Settings.builder(write)

    settings
    |> ToolCall.covered(context)
    |> update_in([:look, "rows"], &Enum.map(&1, fn row -> aside(row) end))
  end

  defp aside(%{"name" => "Id"} = row), do: Map.put(row, "aside", true)
  defp aside(row), do: row

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}

  def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [__MODULE__]}}
end

defmodule MishkaAutomation.Engine.CoveredWritesTest do
  @moduledoc """
  One yes for one write (ADR 0061): the card of an approval lists what the "Use a CMS tool" steps after
  it would change, and its yes counts for a tool that asks first, too. It covers only a write the card
  showed, with the same values, on the record as shown, by a person who could answer the tool's own
  card. Everything else asks for itself.
  """
  # The hub's tools and the step types are plugins on a global event; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.{BlockRule, HubServer, Scope, Tools, Wait}
  alias MishkaAutomation.Engine.CoveredWrites
  alias MishkaAutomation.Engine.CoveredWritesTest.Marked
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Resources.Changes.KeepAnswer
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, WorkSteps}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Test.{OutsideServer, Work}
  alias MishkaAutomationWeb.Decisions.Parts
  alias MishkaCmsCore.Agent.Actions
  alias MishkaCmsCore.Notify.Notification

  @update "hub_ledger:entry:update"
  @changed "What this step does changed since its card. It asks again."
  @other_now "The record changed since this was asked. What stands here now is how it is now."

  defmodule Rewrites do
    @moduledoc false
    def call(%{step: %{"id" => "save", "settings" => settings}} = data),
      do:
        {:reply, put_in(data, [:step, "settings"], put_in(settings, ["args", "title"], "Other"))}

    def call(data), do: {:reply, data}
  end

  setup :automation_site

  setup ctx do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    :ok = plug_in(:step_types, WorkSteps)
    Work.reset()
    policy!(ctx, @update, :ask)

    # Both answer the project's cards; only the first may open the ledger's records.
    [member, reader] =
      for more <- [["admin:dashboard:automation:project"], []] do
        may = ["admin:dashboard:automation:decision" | more]
        person = create_user_with_permissions!(may, site_id: ctx.site.id)

        MishkaAutomation.add_member!(
          %{project_id: ctx.project.id, user_id: person.id, role: :publisher},
          opts(ctx)
        )

        person
      end

    entry =
      Entry
      |> Ash.Changeset.for_create(:create, %{title: "The old title"},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    %{member: member, reader: reader, entry: entry}
  end

  defp policy!(ctx, name, policy) do
    {:ok, _set} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), policy)
  end

  defp approval(settings \\ %{}),
    do: %{
      "id" => "ok",
      "type" => "approval",
      "name" => "Approve it",
      "settings" =>
        Map.merge(%{"prompt" => "Save it?", "answered_by" => ["role:publisher"]}, settings)
    }

  defp save(settings \\ %{}, fields \\ %{}) do
    args = %{"id" => "{{input.id}}", "title" => "{{input.title}}"}

    Map.merge(
      %{
        "id" => "save",
        "type" => "cms.tool_call",
        "name" => "Save it",
        "retry" => %{"max_attempts" => 1},
        "settings" => Map.merge(%{"tool" => @update, "args" => args}, settings)
      },
      fields
    )
  end

  defp work(id), do: %{"id" => id, "type" => "test.work", "name" => "Do " <> id}

  # A run of `steps`, one after the other, started by the site's admin.
  defp run!(ctx, steps, extra \\ %{}),
    do: ctx |> published!(steps, extra) |> started!(ctx, Map.take(extra, [:sandbox]))

  defp published!(ctx, steps, extra \\ %{}) do
    pipes =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft =
      Map.merge(
        %{
          "meta" => %{"name" => "Covered"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
          "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
          "pipes" => pipes
        },
        Map.take(extra, ["groups", "steps", "pipes"])
      )

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp started!(workflow, ctx, extra \\ %{}) do
    input = %{"id" => ctx.entry.id, "title" => "The new title"}

    %{workflow_id: workflow.id, input: input}
    |> Map.merge(extra)
    |> start_run!(opts(ctx))
    |> tap(fn _run -> drain() end)
  end

  defp state(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx)).state
  defp title(ctx), do: Ash.get!(Entry, ctx.entry.id, opts(ctx)).title

  # The run's cards as a page shows them to `person`, the site's admin when none is named.
  defp cards(ctx, run, person \\ nil) do
    person = person || ctx.admin
    for card <- read(ctx, run, person), do: CoveredWrites.as_read_by(card, person)
  end

  # Who may only answer cards reads them on the deck.
  defp read(ctx, run, person) do
    action = if person.id == ctx.admin.id, do: :read, else: :deck_waiting

    Wait
    |> Ash.Query.for_read(action, %{}, opts(ctx, person))
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!()
  end

  defp yes!(ctx, card, person \\ nil, answer \\ %{}) do
    answer = Map.put(answer, "answer", "approved")
    MishkaAutomation.answer_wait!(card, answer, opts(ctx, person || ctx.admin))
    drain()
  end

  defp lines(%{"lines" => lines}), do: lines |> unmarked() |> String.split("\n")

  # The step asks with its own card, and nothing was written.
  defp asks_itself!(ctx, run) do
    assert state(ctx, run) == :waiting
    assert title(ctx) != "The new title"
    assert [_approval, %{step_id: "save", state: :open} = own] = cards(ctx, run)
    own
  end

  defp edit!(ctx, title) do
    ctx.entry
    |> Ash.Changeset.for_update(:update, %{title: title}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()
  end

  describe "a yes to a card that listed the write" do
    test "lets it run: one card, and the record holds what the card said", ctx do
      run = run!(ctx, [approval(), save()])

      assert [%{decision: %{"lets" => [write]}} = card] = cards(ctx, run)
      assert %{"step" => "save", "tool" => @update} = write

      assert [
               "Record: The old title",
               "Title: The new title",
               "Title, as it is now: The old title" | _rest
             ] = lines(write)

      yes!(ctx, card)

      assert state(ctx, run) == :succeeded
      assert title(ctx) == "The new title"
      assert [_only] = cards(ctx, run)

      said = run.id |> MishkaAutomation.run_journal!(opts(ctx)) |> Enum.map(&unmarked(&1.message))
      assert Enum.any?(said, &(&1 =~ "so its yes let it run"))
    end

    test "covers it through the steps between that take nothing from it", ctx do
      run = run!(ctx, [approval(), work("between"), save()])
      [card] = cards(ctx, run)
      yes!(ctx, card)

      assert state(ctx, run) == :succeeded
      assert title(ctx) == "The new title"
    end

    test "is not good for other values than the card showed", ctx do
      run = run!(ctx, [approval(), save()])
      [card] = cards(ctx, run)
      :ok = plug_in("automation:step:before_run", Rewrites)
      yes!(ctx, card)

      own = asks_itself!(ctx, run)

      assert [@changed, "", _record, "Title: Other" | _rest] =
               lines(%{"lines" => own.decision["body"]})

      assert title(ctx) == "The old title"

      yes!(ctx, own)
      assert title(ctx) == "Other"
    end

    test "is not good for a record that changed since the card", ctx do
      run = run!(ctx, [approval(), save()])
      [card] = cards(ctx, run)
      edit!(ctx, "By a person")
      yes!(ctx, card)

      own = asks_itself!(ctx, run)
      assert title(ctx) == "By a person"

      assert [@other_now, "", "Record: By a person" | _rest] =
               lines(%{"lines" => own.decision["body"]})
    end

    test "says nothing of what the answer claims itself", ctx do
      run = run!(ctx, [approval(), save()])
      [%{decision: %{"lets" => [write]} = decision} = card] = cards(ctx, run)

      # A card from before it listed what it lets through.
      card = Ash.Seed.update!(card, %{decision: Map.delete(decision, "lets")})
      yes!(ctx, card, nil, %{"lets" => %{"save" => write["handed"]}})
      asks_itself!(ctx, run)
    end
  end

  test "a row the write's look marks aside is off the lines, and the whole holds it", ctx do
    :ok = plug_in(:step_types, Marked)
    marked = %{"id" => "save", "type" => "test.marked_write", "name" => "Save it"}
    run = run!(ctx, [approval(), marked])

    assert [%{state: :open, decision: %{"lets" => [%{"look" => look}]}} = card] = cards(ctx, run)
    assert [%{"name" => "Id"} = row] = Enum.filter(look["rows"], & &1["aside"])
    assert row["value"] == ctx.entry.id

    page = (&Parts.lets_through/1) |> render_component(%{card: card}) |> LazyHTML.from_fragment()
    said = page |> LazyHTML.query("[data-testid=card-let-lines]") |> LazyHTML.text()
    assert unmarked(said) =~ "Record: The old title"
    refute said =~ ctx.entry.id

    assert page |> LazyHTML.query("[data-testid=card-let-whole]") |> LazyHTML.text() =~
             ctx.entry.id

    yes!(ctx, card)
    assert state(ctx, run) == :succeeded
  end

  describe "who said yes" do
    test "one who could not answer the tool's own card lets nothing through: its own people are asked",
         ctx do
      run = run!(ctx, [approval(), save()])
      [card] = cards(ctx, run)
      yes!(ctx, card, ctx.member)

      own = asks_itself!(ctx, run)
      assert own.asked == ["user:" <> ctx.admin.id]
    end

    test "one the tool's own card names, by a role or by themselves, does", ctx do
      for names <- [["role:editor"], ["user:" <> ctx.member.id]] do
        edit!(ctx, "The old title")
        run = run!(ctx, [approval(), save(%{"answered_by" => names})])
        [card] = cards(ctx, run)
        yes!(ctx, card, ctx.member)

        assert state(ctx, run) == :succeeded
        assert title(ctx) == "The new title"
      end
    end

    test "one who may not open its record lets nothing through, though the tool's card names them",
         ctx do
      run = run!(ctx, [approval(), save(%{"answered_by" => ["role:publisher"]})])
      [card] = cards(ctx, run, ctx.reader)
      yes!(ctx, card, ctx.reader)
      asks_itself!(ctx, run)
    end

    test "a card given to somebody counts as the one who answers it", ctx do
      run = run!(ctx, [approval(), save()])
      [card] = cards(ctx, run)
      {:ok, _given} = Scope.update(card, :give, %{to_id: ctx.member.id}, ctx.admin)
      [card] = cards(ctx, run, ctx.member)
      yes!(ctx, card, ctx.member)
      asks_itself!(ctx, run)
    end

    test "an answer with no person behind it carries no mark", ctx do
      run = run!(ctx, [approval(), save()])
      [card] = cards(ctx, run)

      assert %{"save" => _mark} = CoveredWrites.let_by(card, ctx.admin)
      assert CoveredWrites.let_by(card, nil) == %{}
    end

    test "a yes given in a chat, whose card does not say the write, lets nothing through", ctx do
      run = run!(ctx, [approval(), save()])
      [card] = cards(ctx, run)
      in_chat = [context: KeepAnswer.in_chat("telegram")] ++ opts(ctx, ctx.admin)
      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, in_chat)
      drain()

      asks_itself!(ctx, run)
    end

    test "a master, who could answer the tool's own card on any site, lets it run", ctx do
      master = create_user_with_permissions!(["*"])
      run = run!(ctx, [approval(), save()])
      [card] = cards(ctx, run)
      {:ok, _answered} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, master)
      drain()

      assert state(ctx, run) == :succeeded
      assert title(ctx) == "The new title"
    end

    test "nobody at all, when the card ran out and its step takes that for a yes", ctx do
      run = run!(ctx, [approval(%{"on_timeout" => "approve"}), save()])
      [card] = cards(ctx, run)

      card
      |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      drain()
      asks_itself!(ctx, run)
    end
  end

  describe "who reads what the write says" do
    setup ctx do
      steps = [approval(), save(%{"answered_by" => ["user:" <> ctx.admin.id, "role:editor"]})]
      %{run: run!(ctx, steps)}
    end

    test "every read of the card names the tool alone, whoever reads it", ctx do
      for person <- [ctx.admin, ctx.member, ctx.reader] do
        assert [%{decision: %{"lets" => [write]}} = card] = read(ctx, ctx.run, person)
        assert %{"step" => "save", "tool" => @update, "veiled" => true, "name" => name} = write
        assert map_size(write) == 4
        assert unmarked(name) == "Update an entry"
        refute inspect(card, limit: :infinity, printable_limit: :infinity) =~ "The old title"
      end
    end

    test "a page shows it whole to who could answer its own card and may open its record", ctx do
      for person <- [ctx.admin, ctx.member] do
        assert [%{decision: %{"lets" => [write]}}] = cards(ctx, ctx.run, person)
        assert "Title, as it is now: The old title" in lines(write)
      end

      [as_read] = read(ctx, ctx.run, ctx.reader)
      assert cards(ctx, ctx.run, ctx.reader) == [as_read]
    end

    test "nor does the bell or an email say it", ctx do
      told = Ash.read!(Notification, authorize?: false, tenant: nil)
      assert Enum.any?(told, &(&1.user_id in [ctx.member.id, ctx.reader.id]))
      refute inspect(told, limit: :infinity, printable_limit: :infinity) =~ "The old title"
      refute inspect(told, limit: :infinity, printable_limit: :infinity) =~ "The new title"

      for email <- sent(), said <- [email.subject, email.text_body, email.html_body] do
        refute said =~ "The old title"
        refute said =~ "The new title"
      end
    end

    defp sent do
      receive do
        {:email, email} -> [email | sent()]
        {:emails, emails} -> emails ++ sent()
      after
        0 -> []
      end
    end
  end

  describe "more than one yes" do
    test "of two approvals in a row, only the last before the write lists it", ctx do
      second = Map.merge(approval(), %{"id" => "ok2", "name" => "Approve it too"})
      run = run!(ctx, [approval(), second, save()])

      assert [%{step_id: "ok", decision: first} = card] = cards(ctx, run)
      assert first["lets"] in [nil, []]
      yes!(ctx, card)
      assert title(ctx) == "The old title"

      assert [_first, %{step_id: "ok2", decision: %{"lets" => [_write]}} = card] = cards(ctx, run)
      yes!(ctx, card)
      assert state(ctx, run) == :succeeded
      assert title(ctx) == "The new title"
    end

    test "approvals side by side list nothing, and the write behind their join asks", ctx do
      asks = for id <- ["ok", "ok2"], do: Map.merge(approval(), %{"id" => id, "group" => "ask"})
      steps = asks ++ [Map.put(save(), "group", "save")]

      groups = [
        %{"key" => "ask", "name" => "ask", "mode" => "together"},
        %{"key" => "save", "name" => "save"}
      ]

      pipes = [%{"from" => "ask", "to" => "save"}]
      run = run!(ctx, steps, %{"steps" => steps, "groups" => groups, "pipes" => pipes})

      for card <- cards(ctx, run) do
        assert card.decision["lets"] in [nil, []]
        yes!(ctx, card)
      end

      assert state(ctx, run) == :waiting
      assert title(ctx) == "The old title"
      assert %{step_id: "save", state: :open} = ctx |> cards(run) |> List.last()
    end

    test "a yes after a round of changes counts for what the last card showed", ctx do
      run = run!(ctx, [work("write"), approval(), save()])
      [card] = cards(ctx, run)
      edit!(ctx, "By a person")

      back = %{"answer" => "changes", "back_to" => "write", "note" => "Shorter."}
      MishkaAutomation.answer_wait!(card, back, opts(ctx))
      drain()

      assert [_first, %{step_id: "ok", decision: %{"lets" => [write]}} = again] = cards(ctx, run)
      assert "Title, as it is now: By a person" in lines(write)

      yes!(ctx, again)
      assert title(ctx) == "The new title"
      assert [_first, _again] = cards(ctx, run)
    end
  end

  test "a run started again from a step takes no yes of the run before with it", ctx do
    between = Map.put(work("between"), "retry", %{"max_attempts" => 1})
    workflow = published!(ctx, [approval(), between, save()])

    input = %{"id" => ctx.entry.id, "title" => "The new title", "fail_once" => ["between"]}
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    [card] = cards(ctx, run)
    yes!(ctx, card)
    assert state(ctx, run) == :failed

    again = MishkaAutomation.start_run_from!(run.id, opts(ctx))
    drain()

    assert state(ctx, again) == :waiting
    assert [%{step_id: "save", state: :open}] = cards(ctx, again)
    assert title(ctx) == "The old title"
  end

  test "a version published since changes nothing of a run that waits, nor of its yes", ctx do
    workflow = published!(ctx, [approval(), save()])
    run = started!(workflow, ctx)
    [card] = cards(ctx, run)

    other = put_in(workflow.draft, ["steps", Access.at(1), "settings", "args", "title"], "Other")
    {:ok, _saved} = Scope.update(workflow, :save_draft, %{draft: other}, ctx.admin)

    MishkaAutomation.get_workflow!(workflow.id, opts(ctx))
    |> MishkaAutomation.publish_workflow!(%{}, opts(ctx))

    yes!(ctx, card)

    assert state(ctx, run) == :succeeded
    assert title(ctx) == "The new title"
  end

  describe "a write the card does not list" do
    defp not_listed!(ctx, steps) when is_list(steps), do: not_listed!(ctx, run!(ctx, steps))

    defp not_listed!(ctx, run) do
      assert [%{step_id: "ok", decision: decision} = card] = cards(ctx, run)
      assert decision["lets"] in [nil, []]
      yes!(ctx, card)
      run
    end

    test "one of a risk class asks for itself", ctx do
      run = not_listed!(ctx, [approval(), save(%{}, %{"risk_class" => "payments"})])
      asks_itself!(ctx, run)
    end

    test "one the site's blocklist stops is not listed, and a yes runs none a line stops since",
         ctx do
      workflow = published!(ctx, [approval(), save()])
      listed = started!(workflow, ctx)
      assert [%{decision: %{"lets" => [_write]}} = card] = cards(ctx, listed)

      Ash.create!(BlockRule, %{pattern: @update, why: "Not by a workflow."}, opts(ctx))
      yes!(ctx, card)
      refute state(ctx, listed) == :succeeded

      run = started!(workflow, ctx)
      for card <- cards(ctx, run), do: assert(card.decision["lets"] in [nil, []])
      assert title(ctx) == "The old title"
    end

    test "one whose Guard asks before it asks for itself", ctx do
      run = not_listed!(ctx, [approval(), save(%{}, %{"review" => "before"})])
      assert %{purpose: :review} = asks_itself!(ctx, run)
    end

    test "one that takes a value from a step after the card asks for itself", ctx do
      args = %{"id" => "{{input.id}}", "title" => "{{steps.between.output.id}} later"}
      run = not_listed!(ctx, [approval(), work("between"), save(%{"args" => args})])
      asks_itself!(ctx, run)
    end

    test "one behind a split may run many times for one yes, so it asks for itself", ctx do
      split = [
        %{"key" => "ok", "name" => "ok"},
        %{"key" => "save", "name" => "save", "mode" => "together"}
      ]

      run = run!(ctx, [approval(), save()], %{"groups" => split})
      assert [%{decision: decision} = card] = cards(ctx, run)
      assert decision["lets"] in [nil, []]
      yes!(ctx, card)
      asks_itself!(ctx, run)
    end

    test "a run with one the site keeps for a person, or never allows, is held and asks nobody",
         ctx do
      workflow = published!(ctx, [approval(), save()])

      for cap <- [:person, :never] do
        {:ok, _rule} = Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: cap})
        run = started!(workflow, ctx)
        assert state(ctx, run) == :held
        assert cards(ctx, run) == []
        assert title(ctx) == "The old title"
      end
    end

    test "nor one of a record its tool does not find", ctx do
      args = %{"id" => Ecto.UUID.generate(), "title" => "x"}
      not_listed!(ctx, [approval(), save(%{"args" => args})])
      assert title(ctx) == "The old title"
    end

    test "and a sandbox try lists nothing", ctx do
      run = run!(ctx, [approval(), save()], %{sandbox: true})
      for card <- cards(ctx, run), do: assert(card.decision["lets"] in [nil, []])
      assert title(ctx) == "The old title"
    end
  end

  test "a tool the site stops while the card waits does not run on its yes", ctx do
    run = run!(ctx, [approval(), save()])
    [%{decision: %{"lets" => [_write]}} = card] = cards(ctx, run)
    policy!(ctx, @update, :never)
    yes!(ctx, card)

    assert state(ctx, run) == :waiting
    assert title(ctx) == "The old title"
  end

  test "a tool the site keeps for a person while the card waits does not run on its yes", ctx do
    run = run!(ctx, [approval(), save()])
    [%{decision: %{"lets" => [_write]}} = card] = cards(ctx, run)
    {:ok, _rule} = Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: :person})
    yes!(ctx, card)

    refute state(ctx, run) == :succeeded
    assert title(ctx) == "The old title"
  end

  test "an outside server's tool is listed in its server's words, and asks again once they change",
       ctx do
    schema = %{"type" => "object", "properties" => %{"number" => %{"type" => "integer"}}}
    outside = OutsideServer.start!(tools: [OutsideServer.tool("Close Issue", schema: schema)])

    server =
      HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
        opts(ctx)
      )
      |> Ash.create!()

    drain()
    close = save(%{"tool" => "outside:issues:close_issue", "args" => %{"number" => 7}})

    run = run!(ctx, [approval(), close])
    [%{decision: %{"lets" => [write]}} = card] = cards(ctx, run)

    assert ["In the words of the outside server Issues: " <> _does, "Number: 7"] = lines(write)
    yes!(ctx, card)
    assert_received {:outside_server, _port, %{method: "tools/call"}}
    assert state(ctx, run) == :succeeded

    run = run!(ctx, [approval(), close])
    [card] = cards(ctx, run)
    moved = OutsideServer.start!(tools: [OutsideServer.tool("Close Issue", schema: schema)])

    HubServer
    |> Ash.get!(server.id, opts(ctx))
    |> Ash.Changeset.for_update(:edit, %{url: moved.url}, opts(ctx))
    |> Ash.update!()

    drain()
    yes!(ctx, card)

    refute_received {:outside_server, _port, %{method: "tools/call"}}
    assert [_approval, %{step_id: "save", state: :open}] = cards(ctx, run)
  end

  describe "the marks a cursor keeps" do
    defp cursor(ctx, data),
      do: %{
        run: %{site_id: ctx.site.id, sandbox: false},
        steps: %{"ok" => approval(), "save" => save()},
        edges: [%{from: "ok", to: "save", on: "approved"}],
        blocks: [],
        data: data
      }

    defp answered(answer), do: %{step: approval(), resume: answer}

    test "are good for one visit of the step, and over with the next answer of their card", ctx do
      yes = answered(%{"answer" => "approved", "lets" => %{"save" => "m"}})
      state = ctx |> cursor(%{"visits" => %{"save" => 1}}) |> CoveredWrites.keep(yes, "approved")

      assert CoveredWrites.mark(state, save(), 1) == nil
      assert CoveredWrites.mark(state, save(), 2) == "m"
      assert CoveredWrites.mark(state, save(), 3) == nil

      no = answered(%{"answer" => "changes", "back_to" => "save"})
      state = CoveredWrites.keep(state, no, "changes")
      assert CoveredWrites.mark(state, save(), 2) == nil
    end

    test "are never good for a step no yes but its own may let run", ctx do
      yes = answered(%{"answer" => "approved", "lets" => %{"save" => "m"}})
      state = ctx |> cursor(%{}) |> CoveredWrites.keep(yes, "approved")

      assert CoveredWrites.mark(state, save(), 1) == "m"
      assert CoveredWrites.mark(state, save(%{}, %{"risk_class" => "payments"}), 1) == nil
      assert CoveredWrites.mark(state, save(%{}, %{"review" => "before"}), 1) == nil
    end

    test "leave the cursor's data as it is when a card listed nothing", ctx do
      state = cursor(ctx, %{"steps" => %{}})
      yes = answered(%{"answer" => "approved", "lets" => %{}})
      assert CoveredWrites.keep(state, yes, "approved") == state
    end
  end
end
