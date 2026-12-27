# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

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

  alias MishkaAutomation.Engine.CoveredWrites
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.{HubServer, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, WorkSteps}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Test.{OutsideServer, Work}
  alias MishkaCmsCore.Agent.Actions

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

    member =
      create_user_with_permissions!(["admin:dashboard:automation:decision"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: member.id, role: :publisher},
      opts(ctx)
    )

    entry =
      Entry
      |> Ash.Changeset.for_create(:create, %{title: "The old title"},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    %{member: member, entry: entry}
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
        Map.take(extra, ["groups"])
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

  defp cards(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(opts(ctx))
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
