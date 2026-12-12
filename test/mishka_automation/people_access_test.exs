# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PeopleAccessTest do
  @moduledoc """
  Who answers what (#32, #62): "May answer decision cards of this project" is a recorded setting of
  a person's role that the deck, the answer and the people a card may be given to obey; a role
  given or changed on People is taken back by Undo; removing a person from Automation keeps their
  roles, hands what they own to a publisher and gives it all back. The roster's in-memory "waits
  for" agrees with the deck read as each person, and its reads cost the same for many people as
  for few.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.People.{AccessForm, Roster}
  alias MishkaAutomation.{ProjectMember, Removal, Scope, Wait, Workflow}

  @workflow "admin:dashboard:automation:workflow"

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    draft = %{
      "meta" => %{"name" => "Ask the team"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:runner"]}
        }
      ]
    }

    workflow =
      %{project_id: project.id, draft: draft}
      |> published_workflow!(actor: admin, tenant: site.id)

    run = start_run!(%{workflow_id: workflow.id}, actor: admin, tenant: site.id)
    %{workflow: workflow, run: run}
  end

  defp person!(ctx), do: create_user_with_permissions!([@workflow], site_id: ctx.site.id)

  defp card!(ctx, asked) do
    Wait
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

  defp save(ctx, params, actor \\ nil) do
    AccessForm
    |> Ash.Changeset.for_create(:save, params, actor: actor || ctx.admin, tenant: ctx.site.id)
    |> Ash.create()
  end

  defp deck(ctx, person) do
    {:ok, cards} = MishkaAutomation.deck_waiting(actor: person, tenant: ctx.site.id)
    MapSet.new(cards, & &1.id)
  end

  defp member(ctx, person) do
    ProjectMember
    |> Ash.Query.filter(user_id == ^person.id and project_id == ^ctx.project.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  describe "May answer decision cards of this project" do
    test "off: a card asking for the role does not reach them, nor may they answer it", ctx do
      quiet = person!(ctx)
      {:ok, saved} = save(ctx, %{user_id: quiet.id, project_id: ctx.project.id, role: :runner})
      assert saved.created?
      refute member(ctx, quiet).may_answer

      card = card!(ctx, ["role:runner"])
      named = card!(ctx, ["user:" <> quiet.id])

      assert deck(ctx, quiet) == MapSet.new([named.id])

      assert {:error, _refused} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, quiet)
    end

    test "on: the card reaches them, and Undo puts the setting back", ctx do
      quiet = person!(ctx)
      {:ok, _saved} = save(ctx, %{user_id: quiet.id, project_id: ctx.project.id, role: :runner})
      card = card!(ctx, ["role:runner"])

      {:ok, changed} =
        save(ctx, %{
          user_id: quiet.id,
          project_id: ctx.project.id,
          role: :editor,
          may_answer: true
        })

      refute changed.created?
      assert {changed.was_role, changed.was_may_answer} == {:runner, false}
      assert MapSet.member?(deck(ctx, quiet), card.id)

      assert :ok = AccessForm.undo(changed, ctx.admin)
      assert %{role: :runner, may_answer: false} = member(ctx, quiet)
      refute MapSet.member?(deck(ctx, quiet), card.id)
    end

    test "Undo of a role given anew takes it away", ctx do
      newcomer = person!(ctx)
      {:ok, saved} = save(ctx, %{user_id: newcomer.id, project_id: ctx.project.id, role: :viewer})
      assert :ok = AccessForm.undo(saved, ctx.admin)
      assert member(ctx, newcomer) == nil
    end

    test "a person who may not manage the project's people cannot give a role", ctx do
      runner = person!(ctx)
      {:ok, _saved} = save(ctx, %{user_id: runner.id, project_id: ctx.project.id, role: :runner})
      other = person!(ctx)

      assert {:error, _forbidden} =
               save(ctx, %{user_id: other.id, project_id: ctx.project.id, role: :runner}, runner)

      assert member(ctx, other) == nil
    end
  end

  test "the roster's waits for agrees with the deck read as each person", ctx do
    people =
      for {role, may} <- [runner: true, runner: false, editor: true, viewer: true] do
        person = person!(ctx)

        {:ok, _saved} =
          save(ctx, %{user_id: person.id, project_id: ctx.project.id, role: role, may_answer: may})

        person
      end

    lone = person!(ctx)

    cards =
      for asked <- [["role:runner"], ["role:editor"], ["user:" <> lone.id], ["role:publisher"]],
          do: card!(ctx, asked)

    members = Roster.members(ctx.site.id)
    waiting = Roster.waiting(ctx.site.id)
    roster = Roster.everyone(ctx.site.id)

    for user <- [ctx.admin, lone | people] do
      person =
        roster
        |> Enum.find(&(&1.id == user.id))
        |> Kernel.||(%{id: user.id, site_id: ctx.site.id, user: user, owner?: false})

      shown =
        waiting
        |> Enum.filter(&Roster.waits_for?(&1, person, members))
        |> MapSet.new(& &1.id)

      assert shown == MapSet.intersection(deck(ctx, user), MapSet.new(cards, & &1.id)),
             "for #{user.email}"
    end
  end

  test "the roster agrees with the deck on a sandbox try's card and on level cards", ctx do
    publishers =
      for raise_to <- [nil, 2, 3] do
        person = person!(ctx)

        params =
          %{user_id: person.id, project_id: ctx.project.id, role: :publisher, may_answer: true}
          |> Map.merge(if(raise_to, do: %{raise_to: raise_to}, else: %{}))

        {:ok, _saved} = save(ctx, params)
        person
      end

    tried = List.last(publishers)

    sandbox =
      Wait
      |> Ash.Changeset.for_create(
        :open,
        %{
          run_id: ctx.run.id,
          step_id: "ask",
          kind: :decision,
          decision: %{
            "kind" => "approval",
            "prompt" => "Go?",
            "answered_by" => ["user:" <> tried.id],
            "sandbox_for" => tried.id
          }
        },
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    level =
      Wait
      |> Ash.Changeset.for_create(
        :open_level,
        %{
          workflow_id: ctx.workflow.id,
          title: "Raise it to L3",
          asked: ["user:" <> ctx.admin.id],
          decision: %{"kind" => "approval", "to" => 3, "asked_by_id" => ctx.admin.id}
        },
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    cards = MapSet.new([sandbox.id, level.id])
    members = Roster.members(ctx.site.id)
    waiting = Roster.waiting(ctx.site.id)
    roster = Roster.everyone(ctx.site.id)

    for user <- [ctx.admin | publishers] do
      person = Enum.find(roster, &(&1.id == user.id))

      shown =
        waiting
        |> Enum.filter(&Roster.waits_for?(&1, person, members))
        |> MapSet.new(& &1.id)
        |> MapSet.intersection(cards)

      assert shown == MapSet.intersection(deck(ctx, user), cards), "for #{user.email}"
    end

    [none, two, three] = publishers
    refute level.id in deck(ctx, none)
    refute level.id in deck(ctx, two)
    assert level.id in deck(ctx, three)
    assert sandbox.id in deck(ctx, three)
    refute sandbox.id in deck(ctx, ctx.admin)
  end

  test "a master acting in a picked site gives roles and removes people there", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)
    person = person!(ctx)

    assert {:ok, _saved} =
             save(ctx, %{user_id: person.id, project_id: ctx.project.id, role: :runner}, acting)

    assert %{role: :runner} = member(ctx, person)
  end

  test "a CMS permission given or taken tells People of the person's site", ctx do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    [topic] = MishkaAutomation.Topics.people(ctx.site.id)
    :ok = endpoint.subscribe(topic)

    granter =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:permission"],
        site_id: ctx.site.id
      )

    holder =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    user = MishkaAutomation.People.CmsAccess.user(holder.id)
    {:ok, [_taken]} = MishkaAutomation.People.CmsAccess.take_all(user, granter)

    holder_id = holder.id

    assert_receive %Phoenix.Socket.Broadcast{
      topic: ^topic,
      event: "changed",
      payload: %{user_id: ^holder_id}
    }
  end

  test "taking all of Automation is all or nothing: one that fails leaves every one held", ctx do
    granter =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:permission"],
        site_id: ctx.site.id
      )

    holder =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    user = MishkaAutomation.People.CmsAccess.user(holder.id)
    gone = %{id: Ecto.UUID.generate(), name: "admin:api:automation:*"}
    stale = %{user | permissions: user.permissions ++ [gone]}

    assert {:error, _failed} = MishkaAutomation.People.CmsAccess.take_all(stale, granter)

    held = Enum.map(MishkaAutomation.People.CmsAccess.user(holder.id).permissions, & &1.name)
    assert held == ["admin:dashboard:automation:*"]
  end

  test "a full admin of the site and a master acting in it change Automation's settings", ctx do
    key = "automation.workflows.delete_after_days"
    master = create_user_with_permissions!(["admin:dashboard:*"])
    acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)
    cms_admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
    publisher = person!(ctx)

    for {actor, days} <- [{ctx.admin, 30}, {acting, 40}, {master, 50}, {cms_admin, 60}] do
      assert {:ok, ^days} = MishkaAutomation.Settings.Store.put(actor, ctx.site.id, key, days)
    end

    assert {:error, _refused} =
             MishkaAutomation.Settings.Store.put(publisher, ctx.site.id, key, 1)
  end

  describe "Remove from Automation" do
    setup ctx do
      leaver = person!(ctx)
      publisher = person!(ctx)

      {:ok, _saved} =
        save(ctx, %{
          user_id: leaver.id,
          project_id: ctx.project.id,
          role: :editor,
          may_answer: true
        })

      {:ok, _saved} =
        save(ctx, %{user_id: publisher.id, project_id: ctx.project.id, role: :publisher})

      owned =
        create_workflow!(%{project_id: ctx.project.id, name: "Theirs"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      {:ok, owned} =
        owned
        |> Ash.Changeset.for_update(:hand_over, %{owner_id: leaver.id},
          tenant: ctx.site.id,
          authorize?: false
        )
        |> Ash.update()

      %{leaver: leaver, publisher: publisher, owned: owned}
    end

    defp owner_of(ctx, workflow),
      do: Ash.get!(Workflow, workflow.id, tenant: ctx.site.id, authorize?: false).owner_id

    test "keeps the roles, hands the workflows to the first publisher, and gives it all back",
         ctx do
      {:ok, removal} =
        Scope.create(
          Removal,
          :remove,
          %{user_id: ctx.leaver.id, reason: "Left"},
          ctx.admin,
          ctx.site.id
        )

      assert member(ctx, ctx.leaver) == nil
      # the project's first publisher: the admin who made it
      assert owner_of(ctx, ctx.owned) == ctx.admin.id
      assert [%{"role" => "editor", "may_answer" => true}] = removal.roles

      assert {:error, _given} =
               save(ctx, %{user_id: ctx.leaver.id, project_id: ctx.project.id, role: :viewer})

      assert {:error, _twice} =
               Scope.create(
                 Removal,
                 :remove,
                 %{user_id: ctx.leaver.id, reason: "Again"},
                 ctx.admin,
                 ctx.site.id
               )

      {:ok, _back} = Scope.update(removal, :give_back, %{}, ctx.admin)
      assert %{role: :editor, may_answer: true} = member(ctx, ctx.leaver)
      assert owner_of(ctx, ctx.owned) == ctx.leaver.id

      given = Ash.get!(Removal, removal.id, tenant: ctx.site.id, authorize?: false)
      assert {:error, _again} = Scope.update(given, :give_back, %{}, ctx.admin)
    end

    test "refuses the owner of the site, oneself, and a person who may not manage people", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      for {user_id, actor} <- [
            {owner.id, ctx.admin},
            {ctx.admin.id, ctx.admin},
            {ctx.leaver.id, ctx.publisher}
          ] do
        assert {:error, _refused} =
                 Scope.create(
                   Removal,
                   :remove,
                   %{user_id: user_id, reason: "No"},
                   actor,
                   ctx.site.id
                 )
      end

      assert member(ctx, ctx.leaver)
    end
  end

  test "the roster's reads cost the same for many people as for few", ctx do
    {_few, few} = queries(fn -> {Roster.everyone(ctx.site.id), Roster.members(ctx.site.id)} end)

    for _ <- 1..6 do
      person = person!(ctx)
      {:ok, _saved} = save(ctx, %{user_id: person.id, project_id: ctx.project.id, role: :runner})
    end

    {_many, many} = queries(fn -> {Roster.everyone(ctx.site.id), Roster.members(ctx.site.id)} end)
    assert length(many) == length(few)
    assert Enum.count_until(many, 4) <= 3
  end
end
