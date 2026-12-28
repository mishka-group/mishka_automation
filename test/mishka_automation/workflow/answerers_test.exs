# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.AnswerersTest do
  @moduledoc """
  Who answers the cards of a step that names nobody (#405, `MishkaAutomation.Workflow.Answerers`):
  the people its workflow was made with, from the "New workflow" window to the answer; a step that
  names its own keeps them, a version keeps the people it was published with, and nobody gets a card
  this way that naming them in the step would not give them.
  """
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.{Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Workflow.{Answerers, Draft, PublishNotice, ToDo}
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaAutomationWeb.Workflow.Page
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilderWeb.Live.KindAudit
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Notify.Notification

  doctest Answerers

  @reader "admin:dashboard:automation:workflow"
  @save "knowledge.save"

  setup :automation_site

  setup ctx do
    person = fn -> create_user_with_permissions!([@reader], site_id: ctx.site.id) end
    %{ann: person.(), bob: person.(), cleo: person.()}
  end

  defp approval(settings \\ %{}),
    do: step("ask", "approval", Map.merge(%{"prompt" => "Go?", "answered_by" => []}, settings))

  defp step(id, type, settings),
    do: %{
      "id" => id,
      "group" => "main",
      "type" => type,
      "name" => String.capitalize(id),
      "settings" => settings
    }

  # A workflow as the "New workflow" window makes one, started empty with `people` picked.
  defp made!(ctx, people) do
    MishkaAutomation.create_workflow!(
      %{
        name: "Ask first",
        project_id: ctx.project.id,
        start_with: "empty",
        trigger_type: "manual",
        answered_by: Enum.map(people, & &1.id),
        sandbox_first: false
      },
      opts(ctx)
    )
  end

  defp with_steps(ctx, workflow, steps) do
    group = %{"key" => "main", "name" => "Main"}
    draft = Map.merge(workflow.draft, %{"groups" => [group], "steps" => steps})
    MishkaAutomation.save_draft!(workflow, draft, opts(ctx))
  end

  # The draft names `cards` itself, as an import or the Code view writes it.
  defp naming(ctx, workflow, cards) do
    draft = put_in(workflow.draft, ["metadata", "cards"], %{"answered_by" => cards})
    MishkaAutomation.save_draft!(workflow, draft, opts(ctx))
  end

  defp publish(ctx, workflow, params \\ %{}),
    do: Publishing.publish(%{}, params, %{id: workflow.id, actor: ctx.admin})

  defp live!(ctx, workflow) do
    assert {:ok, %{said: _live}} = publish(ctx, workflow)
    reload(ctx, workflow)
  end

  defp reload(ctx, workflow), do: Ash.get!(MishkaAutomation.Workflow, workflow.id, opts(ctx))

  defp card!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp named(people), do: people |> Enum.map(&("user:" <> &1.id)) |> Enum.sort()

  defp deck(ctx, person) do
    [actor: person, tenant: ctx.site.id]
    |> MishkaAutomation.deck_waiting!()
    |> Enum.map(& &1.id)
  end

  defp answer(card, person),
    do: Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, person)

  defp to_do(ctx, workflow) do
    workflow
    |> Ash.load!([:to_do], opts(ctx))
    |> Map.fetch!(:to_do)
    |> Map.new(&{&1.key, &1.done})
  end

  defp audited(ctx, workflow) do
    seen = %{actor: ctx.admin, site_id: ctx.site.id, id: workflow.id, params: %{}, token: nil}
    {:ok, graph} = workflow.draft |> Document.to_graph() |> Graph.builder()
    document = Graph.dump(graph)

    WorkflowKind
    |> KindAudit.findings(Document.problems(document, seen), document, seen)
    |> Enum.filter(&Publishing.holds?/1)
    |> Enum.map(&{&1.rule, &1[:node]})
  end

  describe "a step that names nobody" do
    test "asks the people picked in the New workflow window, and one of them answers", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann, ctx.bob]), [approval()])
      live = live!(ctx, workflow)
      card = card!(ctx, live)

      assert Enum.sort(card.asked) == named([ctx.ann, ctx.bob])
      assert card.id in deck(ctx, ctx.ann)
      assert card.id in deck(ctx, ctx.bob)
      refute card.id in deck(ctx, ctx.cleo)

      told =
        Notification
        |> Ash.Query.filter(metadata["wait_id"] == ^card.id)
        |> Ash.read!(authorize?: false, tenant: ctx.site.id)
        |> MapSet.new(& &1.user_id)

      assert told == MapSet.new([ctx.ann.id, ctx.bob.id])

      assert {:error, refused} = answer(card, ctx.cleo)
      assert Exception.message(refused) =~ "not one you may answer"
      assert {:ok, %{state: :answered}} = answer(card, ctx.ann)

      drain()
      assert %{state: :succeeded} = Ash.get!(MishkaAutomation.Run, card.run_id, opts(ctx))
    end

    test "asks them in a question too", ctx do
      fields = [%{"name" => "why", "label" => "Why", "type" => "text", "required" => true}]
      settings = %{"prompt" => "Why?", "form" => %{"fields" => fields}}
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [step("ask", "question", settings)])

      assert card!(ctx, live!(ctx, workflow)).asked == named([ctx.ann])
    end

    test "asks them when its tool asks first, and the person of the run with no people", ctx do
      Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      tool = Tools.of(@save, ctx.site.id)
      {:ok, _asks} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :ask)
      args = %{"title" => "Orders", "text" => "Orders ship on Monday."}
      use_tool = step("use", "cms.tool_call", %{"tool" => @save, "args" => args})

      for {people, asked} <- [{[ctx.ann], [ctx.ann]}, {[], [ctx.admin]}] do
        live = live!(ctx, with_steps(ctx, made!(ctx, people), [use_tool]))
        assert card!(ctx, at_level!(live, 4)).asked == named(asked)
      end
    end

    test "is still empty in the draft after a publish, so it follows the workflow's people",
         ctx do
      live = live!(ctx, with_steps(ctx, made!(ctx, [ctx.ann]), [approval()]))

      assert [%{"settings" => settings}] = live.draft["steps"]
      assert settings["answered_by"] in [nil, []]
      assert live.draft["metadata"]["cards"]["answered_by"] == [ctx.ann.id]
      refute Publishing.changed?(Ash.load!(live, [:live_version], opts(ctx)))
    end
  end

  test "a step that names its own people keeps them", ctx do
    own = %{"answered_by" => ["user:" <> ctx.cleo.id]}
    workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval(own)])
    live = live!(ctx, workflow)
    card = card!(ctx, live)

    assert card.asked == named([ctx.cleo])
    refute card.id in deck(ctx, ctx.ann)
    assert {:error, _refused} = answer(card, ctx.ann)
    assert [%{"settings" => ^own}] = for(s <- live.draft["steps"], do: only(s, "answered_by"))
  end

  defp only(step, key), do: %{"settings" => Map.take(step["settings"], [key])}

  test "a run asks the people of the version it runs, never those of a later draft", ctx do
    first = live!(ctx, with_steps(ctx, made!(ctx, [ctx.ann]), [approval()]))
    changed = naming(ctx, first, [ctx.bob.id])
    assert card!(ctx, changed).asked == named([ctx.ann])

    second = live!(ctx, changed)
    assert card!(ctx, second).asked == named([ctx.bob])

    [old] = for v <- MishkaAutomation.list_versions!(first.id, opts(ctx)), v.number == 1, do: v
    back = MishkaAutomation.restore_workflow!(second, old.id, opts(ctx))

    assert card!(ctx, back).asked == named([ctx.ann])
    assert back.draft["metadata"]["cards"]["answered_by"] == [ctx.ann.id]
    assert [%{"settings" => settings}] = back.draft["steps"]
    assert settings["answered_by"] in [nil, []]
  end

  describe "people changed in the settings" do
    defp set(ctx, workflow, people, person \\ nil),
      do: update(workflow, %{answered_by: Enum.map(people, & &1.id)}, person || ctx.admin)

    defp update(workflow, params, person),
      do: Scope.update(workflow, :update_settings, params, person)

    defp kept(workflow), do: Answerers.people(workflow.draft)

    test "hold from the next publish: until then a card asks the people of the live version",
         ctx do
      live = live!(ctx, with_steps(ctx, made!(ctx, [ctx.ann]), [approval()]))
      before = Ash.load!(live, [:live_version], opts(ctx)).live_version

      assert {:ok, changed} = set(ctx, live, [ctx.bob])
      assert kept(changed) == [ctx.bob.id]
      assert changed.unpublished
      assert changed.draft_revision == live.draft_revision + 1

      still = Ash.load!(changed, [:live_version], opts(ctx)).live_version
      assert {still.id, still.definition} == {before.id, before.definition}
      assert card!(ctx, changed).asked == named([ctx.ann])

      card = card!(ctx, live!(ctx, changed))
      assert card.asked == named([ctx.bob])
      refute card.id in deck(ctx, ctx.ann)
      assert {:ok, %{state: :answered}} = answer(card, ctx.bob)
    end

    test "may be nobody, which the to-do list then says", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()])
      assert {:ok, emptied} = set(ctx, workflow, [])

      assert Answerers.of(emptied.draft) == []
      refute is_map_key(emptied.draft["metadata"], "cards")
      assert %{"answers" => false} = to_do(ctx, emptied)
    end

    test "are only people who can open Decisions, counted in one read; those it names already stay",
         ctx do
      gone = ctx.ann
      workflow = with_steps(ctx, made!(ctx, [gone]), [approval()])
      cannot = create_user!(site_id: ctx.site.id)
      master = create_user_with_permissions!([], site_id: nil)

      gone
      |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: []},
        authorize?: false,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      for person <- [cannot, master] do
        assert {:error, %{errors: [error]}} = set(ctx, workflow, [gone, person])

        assert {error.field, error.message} ==
                 {:answered_by, "Pick people who can open Decisions."}

        assert {:error, %{errors: [%{field: :answered_by}]}} =
                 MishkaAutomation.create_workflow(
                   %{name: "Asks", project_id: ctx.project.id, answered_by: [person.id]},
                   opts(ctx)
                 )
      end

      queries = &MishkaAutomation.Test.Case.queries/1
      {{:ok, changed}, added} = queries.(fn -> set(ctx, workflow, [gone, ctx.bob, ctx.cleo]) end)
      assert kept(changed) == Enum.sort([gone.id, ctx.bob.id, ctx.cleo.id])

      {{:ok, _left}, taken_out} = queries.(fn -> set(ctx, changed, [gone]) end)
      assert length(added) == length(taken_out) + 1
    end

    test "leave the steps, the other settings and the roles beside them as they were", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()])
      roles = ["role:editor", "permission:admin:dashboard:automation:decision"]
      workflow = naming(ctx, workflow, ["user:" <> ctx.ann.id | roles])

      assert {:ok, changed} = set(ctx, workflow, [ctx.bob])
      assert Answerers.of(changed.draft) == ["user:" <> ctx.bob.id | roles]
      assert Map.delete(changed.draft, "metadata") == Map.delete(workflow.draft, "metadata")

      others = &(&1.draft["metadata"] |> Map.delete("cards"))
      assert others.(changed) == others.(workflow)
    end

    test "are not moved by a save of the other settings, nor by the same people again", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann, ctx.bob]), [approval()])

      for params <- [
            %{keep_days: 90},
            %{name: "Ask them first"},
            %{answered_by: [ctx.bob.id, ctx.ann.id]}
          ] do
        assert {:ok, saved} = update(workflow, params, ctx.admin)
        assert saved.draft_revision == workflow.draft_revision
        assert saved.draft["metadata"] == workflow.draft["metadata"]
      end
    end

    test "are refused over a draft saved since, and an older draft's save over them", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()])
      newer = with_steps(ctx, workflow, [approval(%{"prompt" => "Really?"})])

      assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
               set(ctx, workflow, [ctx.bob])

      assert reload(ctx, workflow).draft == newer.draft

      assert {:ok, changed} = set(ctx, newer, [ctx.bob])

      assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
               Scope.update(
                 newer,
                 :save_draft,
                 %{draft: newer.draft, stamp: newer.draft_revision},
                 ctx.admin
               )

      assert kept(reload(ctx, changed)) == [ctx.bob.id]
    end

    test "are people of the site, at most 20, set by who may change its settings", ctx do
      stranger = create_user_with_permissions!([@reader], site_id: create_site!().id)
      workflow = made!(ctx, [ctx.ann])

      for people <- [[stranger], [ctx.ann, stranger], for(_n <- 1..21, do: %{id: uuid()})] do
        assert {:error, %{errors: [%{field: :answered_by} | _more]}} = set(ctx, workflow, people)
      end

      member = create_user_with_permissions!([@reader], site_id: ctx.site.id)

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: member.id, role: :editor},
        opts(ctx)
      )

      for person <- [member, ctx.bob, stranger] do
        assert {:error, %Ash.Error.Forbidden{}} = set(ctx, workflow, [ctx.bob], person)
      end

      assert kept(reload(ctx, workflow)) == [ctx.ann.id]
    end

    test "keep somebody who left until they are taken out, and take nobody new who is not here",
         ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann, ctx.bob]), [approval()])
      Ash.destroy!(ctx.ann, authorize?: false, tenant: ctx.site.id)

      assert {:ok, more} = set(ctx, workflow, [ctx.ann, ctx.bob, ctx.cleo])
      assert ctx.ann.id in kept(more)
      assert {:ok, without} = set(ctx, more, [ctx.bob, ctx.cleo])
      assert {:error, _refused} = set(ctx, without, [ctx.ann, ctx.bob, ctx.cleo])
    end

    test "are set by a master too, and an archived workflow keeps its own", ctx do
      master = create_user_with_permissions!(["*"])
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()])

      assert {:ok, changed} = set(ctx, workflow, [ctx.bob], master)
      assert kept(changed) == [ctx.bob.id]

      archived = MishkaAutomation.archive_workflow!(changed, opts(ctx))
      assert {:error, _refused} = set(ctx, archived, [ctx.ann])
      assert kept(reload(ctx, archived)) == [ctx.bob.id]
    end

    defp uuid, do: Ash.UUID.generate()
  end

  describe "the workflow's page, the Audit and a publish agree" do
    test "when the workflow names its people", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()])

      assert %{"answers" => true, "set_up" => true} = to_do(ctx, workflow)
      assert audited(ctx, workflow) == []
      assert Page.answerers(workflow, ctx.admin) |> Enum.map(& &1.id) == [ctx.ann.id]
      assert {:ok, _live} = publish(ctx, workflow)
    end

    test "when neither names anybody, or only what names nobody", ctx do
      for cards <- [nil, [], ["Ann"], "Ann", [""]] do
        workflow =
          ctx |> with_steps(made!(ctx, []), [approval()]) |> then(&naming(ctx, &1, cards))

        assert %{"answers" => false, "set_up" => false} = to_do(ctx, workflow)
        assert audited(ctx, workflow) == [{"answers", "ask"}]
        assert {:error, refused} = publish(ctx, workflow)
        assert unmarked(refused) =~ "Someone answers its cards"

        assert {:error, error} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
        assert unmarked(Exception.message(error)) =~ "Who answers its cards is required"
      end
    end

    test "when something else of the step is missing: the people are not asked for again", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval(%{"prompt" => ""})])

      assert %{"answers" => true, "set_up" => false} = to_do(ctx, workflow)
      assert [%{"message" => message}] = DraftChange.problems(workflow.draft)
      assert unmarked(message) =~ "Prompt"
      assert audited(ctx, workflow) == [{"step_setting", "ask"}]
    end
  end

  test "the window takes no more people than a card may ask", ctx do
    ids = for _n <- 1..21, do: Ash.UUID.generate()

    assert {:error, error} =
             MishkaAutomation.create_workflow(
               %{name: "Many", project_id: ctx.project.id, answered_by: ids},
               opts(ctx)
             )

    assert [%{field: :answered_by}] = error.errors
  end

  describe "nobody gets a card that naming them in the step would not give them:" do
    setup ctx do
      member = create_user_with_permissions!([@reader], site_id: ctx.site.id)
      silent = create_user_with_permissions!([@reader], site_id: ctx.site.id)

      for {user, more} <- [{member, %{}}, {silent, %{may_answer: false}}] do
        %{project_id: ctx.project.id, user_id: user.id, role: :editor}
        |> Map.merge(more)
        |> MishkaAutomation.add_member!(opts(ctx))
      end

      %{
        member: member,
        silent: silent,
        decider:
          create_user_with_permissions!(["admin:dashboard:automation:decision"],
            site_id: ctx.site.id
          ),
        stranger: create_user_with_permissions!([@reader], site_id: create_site!().id),
        master: create_user_with_permissions!(["admin:dashboard:automation:decision"]),
        gone: create_user_with_permissions!([@reader], site_id: ctx.site.id)
      }
    end

    # The people who see the card and may answer it, by their name in the test's context.
    @cast ~w(ann admin member silent decider stranger master gone)a

    for {kind, names, answer} <- [
          {"a person of the site", {:user, :ann}, [:ann]},
          {"a person of another site", {:user, :stranger}, []},
          {"a person who is gone", {:user, :gone}, []},
          {"a master", {:user, :master}, []},
          {"a role of the project", "role:editor", [:member]},
          {"a role no member of it holds", "role:nobody", []},
          {"a permission", "permission:admin:dashboard:automation:decision", [:decider]}
        ] do
      @names names
      @answer answer
      test "#{kind}", ctx do
        name = name(@names, ctx)
        own = approval(%{"answered_by" => [name]})
        in_step = ctx |> with_steps(made!(ctx, []), [own]) |> then(&live!(ctx, &1))

        in_workflow =
          ctx
          |> with_steps(made!(ctx, []), [approval()])
          |> then(&naming(ctx, &1, [name]))
          |> then(&live!(ctx, &1))

        Ash.destroy!(ctx.gone, authorize?: false, tenant: ctx.site.id)

        [said, inherited] = for live <- [in_step, in_workflow], do: card!(ctx, live)
        assert inherited.asked == said.asked

        # Who holds all of Automation, and a master, reads and answers every card, named or not.
        may = who(ctx, inherited)
        assert may == who(ctx, said)
        assert may -- [:admin, :master] == @answer
      end
    end

    defp name({:user, key}, ctx), do: "user:" <> ctx[key].id
    defp name(name, _ctx), do: name

    # As the rule reads it, and each one it leaves out is refused by the answer itself too.
    defp who(ctx, card) do
      {may, others} = Enum.split_with(@cast, &Audience.may?(card, ctx[&1].id))

      for key <- others -- [:gone],
          do: assert({:error, _refused} = answer(card, ctx[key]), "#{key} answered")

      may
    end

    test "a member whose project no longer sends them cards is not asked", ctx do
      live =
        ctx
        |> with_steps(made!(ctx, []), [approval()])
        |> then(&naming(ctx, &1, ["role:editor"]))
        |> then(&live!(ctx, &1))

      card = card!(ctx, live)
      assert card.id in deck(ctx, ctx.member)

      MishkaAutomation.ProjectMember
      |> Ash.Query.filter(user_id == ^ctx.member.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
      |> MishkaAutomation.remove_member!(opts(ctx))

      refute card.id in deck(ctx, ctx.member)
      assert {:error, _refused} = answer(card, ctx.member)
    end

    test "the window refuses a person of another site", ctx do
      assert_raise Ash.Error.Invalid, ~r/Pick people who can open Decisions/, fn ->
        made!(ctx, [ctx.stranger])
      end
    end

    test "a sandbox try that asks its starter asks nobody else", ctx do
      workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()])

      run =
        start_run!(%{workflow_id: workflow.id, sandbox: true, ask_people: true}, opts(ctx))

      drain()

      card =
        Wait
        |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
        |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      assert card.asked == named([ctx.admin])
      refute card.id in deck(ctx, ctx.ann)
    end
  end

  test "the people picked in the window hear of a new version when the publisher says so", ctx do
    workflow = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()])
    assert {:ok, _live} = publish(ctx, workflow, %{"tell" => true})

    assert Notification
           |> Ash.Query.filter(type == ^PublishNotice.type() and user_id == ^ctx.ann.id)
           |> Ash.exists?(authorize?: false, tenant: ctx.site.id)
  end

  test "unanswered steps are those that ask, name nobody and whose workflow names nobody", ctx do
    ask = approval()
    own = %{approval(%{"answered_by" => ["role:publisher"]}) | "id" => "own"}
    log = step("note", "flow.log", %{"message" => "Hi"})
    steps = [ask, own, log]

    assert [%{"id" => "ask"}] = ToDo.unanswered(%{"steps" => steps})
    cards = %{"cards" => %{"answered_by" => [ctx.ann.id]}}
    assert ToDo.unanswered(%{"steps" => steps, "metadata" => cards}) == []
  end

  test "a definition gives its draft back without what it took from the workflow", ctx do
    draft = with_steps(ctx, made!(ctx, [ctx.ann]), [approval()]).draft
    assert {:ok, definition} = Draft.definition(draft)
    assert [%{settings: %{answered_by: asked}}] = definition.steps
    assert asked == named([ctx.ann])

    back = Draft.of(definition)
    assert back["metadata"] == draft["metadata"]
    assert {:ok, ^definition} = Draft.definition(back)
  end
end
