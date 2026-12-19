# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.DeckTest do
  # One test runs the engine, whose Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  @workflow "admin:dashboard:automation:workflow"
  @decision "admin:dashboard:automation:decision"

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    people =
      for role <- [:runner, :editor, :publisher], into: %{} do
        user = create_user_with_permissions!([@workflow], site_id: site.id)

        MishkaAutomation.add_member!(%{project_id: project.id, user_id: user.id, role: role},
          actor: admin,
          tenant: site.id
        )

        {role, user}
      end

    draft = %{
      "meta" => %{"name" => "Deck"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    workflow =
      %{project_id: project.id, draft: draft}
      |> published_workflow!(actor: admin, tenant: site.id)

    run =
      start_run!(%{workflow_id: workflow.id},
        actor: people.runner,
        tenant: site.id
      )

    %{people: people, run: run}
  end

  defp card!(ctx, asked) do
    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open,
      %{
        run_id: ctx.run.id,
        step_id: "ask",
        kind: :decision,
        decision: %{"kind" => "approval", "prompt" => "Go?", "answered_by" => asked}
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  # The run's own card, at its approval step, ended with no answer.
  defp ended!(ctx) do
    drain()

    MishkaAutomation.list_waits!(actor: ctx.admin, tenant: ctx.site.id)
    |> Enum.find(&(&1.run_id == ctx.run.id and &1.state == :open))
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      authorize?: false,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.update!()
  end

  defp ids(ctx, actor, read \\ :deck_waiting) do
    {:ok, cards} = apply(MishkaAutomation, read, [[actor: actor, tenant: ctx.site.id]])
    cards |> Enum.map(& &1.id) |> MapSet.new()
  end

  test "each way of naming who answers lets that person read the card, and no one else", ctx do
    named = create_user_with_permissions!([@decision], site_id: ctx.site.id)

    holder =
      create_user_with_permissions!([@decision, "admin:dashboard:blog:*"], site_id: ctx.site.id)

    by_user = card!(ctx, ["user:" <> named.id])
    by_role = card!(ctx, ["role:editor"])
    by_permission = card!(ctx, ["permission:admin:dashboard:blog:post"])

    assert ids(ctx, named) == MapSet.new([by_user.id])
    assert ids(ctx, holder) == MapSet.new([by_permission.id])
    assert ids(ctx, ctx.people.editor) == MapSet.new([by_role.id])
    assert ids(ctx, ctx.people.publisher) == MapSet.new([by_role.id])
    assert ids(ctx, ctx.people.runner) == MapSet.new()
  end

  test "a master and a holder of all of Automation read every card", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    cards =
      for asked <- [["role:editor"], ["user:" <> Ash.UUID.generate()]], do: card!(ctx, asked)

    all = MapSet.new(cards, & &1.id)
    assert ids(ctx, master) == all
    assert ids(ctx, ctx.admin) == all
  end

  test "another site's person reads nothing of this site", ctx do
    card!(ctx, ["role:editor"])
    other = create_site!()
    outsider = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert MishkaAutomation.deck_waiting(actor: outsider, tenant: ctx.site.id) in [
             {:ok, []},
             {:error, %Ash.Error.Forbidden{}}
           ]
  end

  describe "the deck and the answer ask one rule in the database" do
    defp holding!(ctx, name) do
      user = create_user_with_permissions!([@decision], site_id: ctx.site.id)
      permission = Ash.Seed.seed!(MishkaCmsCore.Accounts.Permission, %{name: name})

      Ash.Seed.seed!(MishkaCmsCore.Accounts.UserPermission, %{
        user_id: user.id,
        permission_id: permission.id
      })

      Ash.load!(user, [permissions: [:name]], authorize?: false, tenant: nil)
    end

    test "a wildcard in the middle of a held name covers one segment, as the answer reads it",
         ctx do
      holder = holding!(ctx, "x:*:z")
      one = card!(ctx, ["permission:x:a:z"])
      deeper = card!(ctx, ["permission:x:a:b:z"])

      assert ids(ctx, holder) == MapSet.new([one.id])

      assert {:error, error} =
               MishkaAutomation.Scope.update(
                 deeper,
                 :answer,
                 %{answer: %{"answer" => "approved"}},
                 holder
               )

      assert Exception.message(error) =~ "not one you may answer"
    end

    test "a card asking for an API permission waits for no one on the dashboard", ctx do
      api =
        create_user_with_permissions!([@decision, "admin:api:automation:*"], site_id: ctx.site.id)

      card!(ctx, ["permission:admin:api:automation:decision"])

      assert ids(ctx, api) == MapSet.new()
    end

    test "who may answer a card is one query of the site's people, a role or a name", ctx do
      card = card!(ctx, ["role:editor"])
      {people, sources} = queries(fn -> MishkaAutomation.Decisions.People.may_answer(card) end)

      assert ctx.people.editor.id in Enum.map(people, & &1.id)
      refute ctx.people.runner.id in Enum.map(people, & &1.id)
      assert length(sources) == 1

      for _ <- 1..5, do: create_user_with_permissions!([@decision], site_id: ctx.site.id)
      {_people, more} = queries(fn -> MishkaAutomation.Decisions.People.may_answer(card) end)
      assert more == sources
    end

    test "the deck is one query, and an answer reads its card once more to check it", ctx do
      card = card!(ctx, ["role:editor"])

      editor =
        Ash.load!(ctx.people.editor, [permissions: [:name]], authorize?: false, tenant: nil)

      {deck, sources} = queries(fn -> ids(ctx, editor) end)
      assert deck == MapSet.new([card.id])
      assert sources == ["mishka_automation_waits"]

      changeset = Ash.Changeset.new(card) |> Ash.Changeset.set_tenant(ctx.site.id)

      {checked, sources} =
        queries(fn ->
          MishkaAutomation.Resources.Validations.MayAnswer.validate(changeset, [], %{
            actor: editor
          })
        end)

      assert checked == :ok
      assert sources == ["mishka_automation_waits"]
    end
  end

  describe "who sees which card (#124)" do
    # A published workflow of `project` on `site` with an approval step, and a run of it stopped
    # there: the run's own card waits.
    defp site_run!(site, admin, project, name) do
      draft = %{
        "meta" => %{"name" => name},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "ask",
            "group" => "main",
            "type" => "approval",
            "name" => "Ask",
            "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
          }
        ]
      }

      workflow =
        %{project_id: project.id, draft: draft}
        |> published_workflow!(actor: admin, tenant: site.id)

      run = start_run!(%{workflow_id: workflow.id}, actor: admin, tenant: site.id)
      %{run: run, workflow: workflow, site: site}
    end

    defp read(actor, args, tenant, action \\ :deck_waiting) do
      MishkaAutomation.Wait
      |> Ash.Query.for_read(action, args, actor: actor, tenant: tenant)
      |> Ash.read!(actor: actor, tenant: tenant)
      |> MapSet.new(& &1.id)
    end

    defp answer(card, actor) do
      MishkaAutomation.Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, actor)
    end

    defp own_card!(ctx) do
      drain()

      MishkaAutomation.list_waits!(actor: ctx.admin, tenant: ctx.site.id)
      |> Enum.find(&(&1.run_id == ctx.run.id and &1.state == :open))
    end

    test "a CMS full admin of a site reads and answers every card of it, none of another", ctx do
      other = automation_site(%{})
      elsewhere = site_run!(other.site, other.admin, other.project, "Elsewhere")
      drain()

      for held <- [["admin:dashboard:*"], ["admin:*"], ["*"]] do
        full = create_user_with_permissions!(held, site_id: ctx.site.id)
        named = card!(ctx, ["user:" <> Ash.UUID.generate()])
        own = own_card!(ctx)

        assert MishkaAutomation.Resources.Preparations.MayAnswer.reads_all?(full)
        assert MapSet.subset?(MapSet.new([named.id, own.id]), read(full, %{}, ctx.site.id))
        assert read(full, %{site_id: other.site.id}, ctx.site.id) == MapSet.new()
        assert read(full, %{}, other.site.id) == MapSet.new()

        refute elsewhere.run.id in Enum.map(
                 MishkaAutomation.deck_waiting!(actor: full, tenant: ctx.site.id),
                 & &1.run_id
               )
      end

      full = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      assert {:ok, %{answer_kind: :approved}} = answer(own_card!(ctx), full)
    end

    test "a person who reads only the cards naming them gets nothing more, and no other site",
         ctx do
      named = create_user_with_permissions!([@decision], site_id: ctx.site.id)
      mine = card!(ctx, ["user:" <> named.id])
      card!(ctx, ["role:editor"])
      other = create_site!()

      refute MishkaAutomation.Resources.Preparations.MayAnswer.reads_all?(named)
      assert read(named, %{}, ctx.site.id) == MapSet.new([mine.id])
      assert read(named, %{only_mine: true}, ctx.site.id) == MapSet.new([mine.id])
      assert read(named, %{site_id: ctx.site.id}, ctx.site.id) == MapSet.new([mine.id])
      assert read(named, %{site_id: other.id}, ctx.site.id) == MapSet.new()

      refused = card!(ctx, ["role:publisher"])
      assert {:error, error} = answer(refused, named)
      assert Exception.message(error) =~ "not one you may answer"
    end

    test "a site's full admin narrows to the cards that name them", ctx do
      full = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      by_user = card!(ctx, ["user:" <> full.id])
      by_permission = card!(ctx, ["permission:admin:dashboard:blog:post"])
      card!(ctx, ["user:" <> Ash.UUID.generate()])
      card!(ctx, ["role:editor"])

      assert read(full, %{only_mine: true}, ctx.site.id) ==
               MapSet.new([by_user.id, by_permission.id])
    end

    test "a master reads every site, narrowed by site, workflow and Assigned to me", ctx do
      master = create_user_with_permissions!(["admin:dashboard:automation:*"])
      other = automation_site(%{})
      first = site_run!(ctx.site, ctx.admin, ctx.project, "First")
      second = site_run!(ctx.site, ctx.admin, ctx.project, "Second")
      elsewhere = site_run!(other.site, other.admin, other.project, "Elsewhere")
      drain()

      by_master = card!(ctx, ["user:" <> master.id])
      by_permission = card!(ctx, ["permission:admin:dashboard:automation:decision"])
      by_role = card!(ctx, ["role:editor"])

      cards = MishkaAutomation.deck_waiting!(actor: master)
      run_of = Map.new(cards, &{&1.run_id, &1.id})
      every = MapSet.new(cards, & &1.id)

      for run <- [first.run, second.run, elsewhere.run, ctx.run], do: assert(run_of[run.id])
      assert MapSet.subset?(MapSet.new([by_master.id, by_permission.id, by_role.id]), every)

      assert read(master, %{site_id: other.site.id}, nil) ==
               MapSet.new([run_of[elsewhere.run.id]])

      assert read(master, %{workflow_id: second.workflow.id}, nil) ==
               MapSet.new([run_of[second.run.id]])

      assert read(master, %{site_id: other.site.id, workflow_id: second.workflow.id}, nil) ==
               MapSet.new()

      assert read(master, %{only_mine: true}, nil) == MapSet.new([by_master.id, by_permission.id])

      assert {:ok, %{answer_kind: :approved}} =
               MishkaAutomation.Wait
               |> Ash.get!(run_of[elsewhere.run.id], tenant: other.site.id, authorize?: false)
               |> answer(master)
    end

    test "the picks and Assigned to me cost no query of their own", ctx do
      master = create_user_with_permissions!(["admin:dashboard:automation:*"])
      card!(ctx, ["user:" <> master.id])
      args = %{site_id: ctx.site.id, workflow_id: Ash.UUID.generate(), only_mine: true}

      {_ids, queries} = queries(fn -> read(master, args, nil) end)
      assert [_one] = queries
    end
  end

  test "each tab reads only its own cards, in one query", ctx do
    ended = ended!(ctx)
    open = card!(ctx, ["role:publisher"])
    editor = ctx.people.publisher

    {waiting, queries} = queries(fn -> ids(ctx, editor) end)
    assert waiting == MapSet.new([open.id])

    assert ids(ctx, editor, :deck_expired) == MapSet.new([ended.id])
    assert ids(ctx, editor, :deck_answered) == MapSet.new()
    assert [_one] = queries
  end
end
