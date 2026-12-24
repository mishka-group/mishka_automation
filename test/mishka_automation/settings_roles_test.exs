# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.RolesTest do
  @moduledoc """
  "Who may use it" on the Settings page (#31) is the table the project policies read
  (`MishkaAutomation.Settings.Roles`, `MishkaAutomation.Resources.Checks.ProjectRole`): taking an
  ability from a role refuses its people at once, giving one lets them in, on that site only, and
  a role without `answer` no longer answers the project's role cards. A save is checked, and a
  permission card names the people who hold the permission.
  """
  # The settings cache is every test's.
  use MishkaAutomation.Test.Case, async: false
  use ExUnitProperties

  require Ash.Query

  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Settings.Roles
  alias MishkaAutomation.Wait
  alias MishkaCmsCore.Runtime.States.SettingsState

  setup :automation_site

  setup ctx do
    workflow =
      %{project_id: ctx.project.id, draft: trigger_draft(%{"type" => "manual"})}
      |> published_workflow!(opts(ctx))

    %{workflow: workflow}
  end

  defp member!(ctx, role) do
    person =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: person.id, role: role},
      opts(ctx)
    )

    person
  end

  defp start(ctx, person),
    do: MishkaAutomation.start_run(%{workflow_id: ctx.workflow.id}, opts(ctx, person))

  test "a runner whose role loses Run by hand is refused at once, and lets in again when it is back",
       ctx do
    runner = member!(ctx, :runner)
    assert {:ok, _run} = start(ctx, runner)

    assert {:ok, ~w(see answer)} = Roles.save(ctx.admin, ctx.site.id, "runner", ~w(see answer))
    assert Roles.holding("run", ctx.site.id) == [:editor, :publisher]
    assert {:error, %Ash.Error.Forbidden{}} = start(ctx, runner)

    assert {:ok, _abilities} = Roles.save(ctx.admin, ctx.site.id, "runner", ~w(see run answer))
    assert {:ok, _run} = start(ctx, runner)
  end

  test "a viewer given Run by hand may start a run, and the other sites keep theirs", ctx do
    viewer = member!(ctx, :viewer)
    assert {:error, %Ash.Error.Forbidden{}} = start(ctx, viewer)

    assert {:ok, ~w(see run)} = Roles.save(ctx.admin, ctx.site.id, "viewer", ~w(see run))
    assert {:ok, _run} = start(ctx, viewer)
    assert Roles.role_abilities("viewer", create_site!().id) == ["see"]
  end

  test "an editor without Change a draft cannot save a draft", ctx do
    editor = member!(ctx, :editor)

    assert {:ok, _workflow} =
             MishkaAutomation.save_draft(ctx.workflow, ctx.workflow.draft, opts(ctx, editor))

    assert {:ok, _abilities} = Roles.save(ctx.admin, ctx.site.id, "editor", ~w(see run answer))

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.save_draft(ctx.workflow, ctx.workflow.draft, opts(ctx, editor))
  end

  test "a role without Answer decision cards no longer gets the project's role cards", ctx do
    runner = member!(ctx, :runner)
    run = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))

    card =
      Wait
      |> Ash.Changeset.for_create(
        :open,
        %{
          run_id: run.id,
          step_id: "s",
          kind: :decision,
          decision: %{"kind" => "approval", "prompt" => "Go?", "answered_by" => ["role:runner"]}
        },
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    deck = fn ->
      {:ok, cards} = MishkaAutomation.deck_waiting(actor: runner, tenant: ctx.site.id)
      MapSet.new(cards, & &1.id)
    end

    waits? = fn -> Roster.one(ctx.site.id, runner.id).waiting == MapSet.size(deck.()) end

    assert MapSet.member?(deck.(), card.id)
    assert waits?.()

    assert {:ok, _abilities} = Roles.save(ctx.admin, ctx.site.id, "runner", ~w(see run))
    refute MapSet.member?(deck.(), card.id)
    assert waits?.()
  end

  test "a role must see to do anything, may publish only when it edits, and the owner stays whole",
       ctx do
    assert {:ok, kept} = Roles.save(ctx.admin, ctx.site.id, "editor", ["see", "edit", "raise"])
    assert kept == ["see", "edit"]
    assert Roles.role_abilities("editor", ctx.site.id) == kept

    assert {:error, _sentence} = Roles.save(ctx.admin, ctx.site.id, "editor", ["edit"])
    assert {:error, _sentence} = Roles.save(ctx.admin, ctx.site.id, "editor", ["see", "publish"])
    assert {:error, _sentence} = Roles.save(ctx.admin, ctx.site.id, "owner", [])
    assert Roles.role_abilities("owner", ctx.site.id) == Roles.abilities()

    person = create_user_with_permissions!([], site_id: ctx.site.id)
    assert {:error, _refused} = Roles.save(person, ctx.site.id, "editor", ["see"])
  end

  test "a permission card names the people of the site who hold it, by a wildcard too", ctx do
    holder =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    _elsewhere =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    _none = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: ctx.site.id)

    %{count: 2, names: names} = Roles.holders("admin:dashboard:automation", ctx.site.id)
    assert Enum.sort(names) == Enum.sort([to_string(ctx.admin.email), to_string(holder.email)])
    assert %{count: 0} = Roles.holders("admin:api:automation", ctx.site.id)
  end

  test "a bot's account is not counted among the people a permission card names", ctx do
    installer = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    refute MishkaAutomation.Provision.install(ctx.site.id, installer)[:error]
    key = "admin:dashboard:automation"
    before = Roles.holders(key, ctx.site.id)

    bot =
      MishkaAutomation.make_bot!(
        %{name: "Site helper", job: "Answers from the notes.", tools: ["knowledge.search"]},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    :ok = Account.open(bot.account_id, ctx.site.id, ["admin:dashboard:automation:workflow"])
    assert Roles.holders(key, ctx.site.id) == before
  end

  describe "the roles that answer on every site at once" do
    setup do
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      :ok
    end

    defp answering_members(level, ids) do
      MishkaAutomation.ProjectMember
      |> Ash.Query.filter(id in ^ids and ^ProjectRole.answering_expr(level, :all))
      |> Ash.read!(action: :read_any, authorize?: false)
      |> MapSet.new(& &1.id)
    end

    test "a site keeping the shipped table is no override; a changed one is", ctx do
      assert %{default: [:runner, :editor, :publisher], sites: sites} = Roles.answer_sets()
      refute Map.has_key?(sites, ctx.site.id)

      assert {:ok, _abilities} = Roles.save(ctx.admin, ctx.site.id, "runner", ~w(see run))
      assert Roles.answer_sets().sites[ctx.site.id] == [:editor, :publisher]
    end

    test "two sites with the same override share one clause, each member read on its own site",
         ctx do
      other = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
      project = create_project!(actor: admin, tenant: other.id)

      for {site_id, actor} <- [{ctx.site.id, ctx.admin}, {other.id, admin}] do
        assert {:ok, _abilities} = Roles.save(actor, site_id, "runner", ~w(see run))
      end

      sites = Roles.answer_sets().sites
      assert sites[ctx.site.id] == [:editor, :publisher]
      assert sites[other.id] == sites[ctx.site.id]

      clause = ProjectRole.answering_expr(:runner, :all) |> inspect()
      assert clause =~ ctx.site.id and clause =~ other.id

      runners =
        for {site_id, project_id, role} <- [
              {ctx.site.id, ctx.project.id, :runner},
              {ctx.site.id, ctx.project.id, :editor},
              {other.id, project.id, :runner},
              {other.id, project.id, :publisher}
            ] do
          user = create_user!(site_id: site_id)

          Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
            site_id: site_id,
            project_id: project_id,
            user_id: user.id,
            role: role
          })
        end

      [_runner, editor, _other_runner, publisher] = runners

      assert answering_members(:runner, Enum.map(runners, & &1.id)) ==
               MapSet.new([editor.id, publisher.id])
    end

    property "every member is read as the role table of its own site answers", ctx do
      sites = [ctx.site.id, create_site!().id, create_site!().id]

      project_ids =
        Map.new(
          sites,
          &{&1, Ash.Seed.seed!(MishkaAutomation.Project, %{site_id: &1, name: "P", slug: "p"}).id}
        )

      members =
        for site_id <- sites, role <- ProjectRole.roles() do
          Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
            site_id: site_id,
            project_id: project_ids[site_id],
            user_id: create_user!(site_id: site_id).id,
            role: role
          })
        end

      ids = Enum.map(members, & &1.id)
      answers = StreamData.list_of(StreamData.boolean(), length: 4)

      check all(
              tables <-
                StreamData.list_of(StreamData.one_of([StreamData.constant(nil), answers]),
                  length: 3
                ),
              level <- StreamData.member_of(ProjectRole.roles()),
              max_runs: 60
            ) do
        for {site_id, table} <- Enum.zip(sites, tables) do
          case table do
            nil ->
              :ok = SettingsState.delete(site_id, Roles.key())

            answers ->
              value =
                Roles.roles()
                |> Enum.zip(answers)
                |> Map.new(fn {role, answer?} ->
                  {role, if(answer?, do: ~w(see answer), else: ~w(see))}
                end)

              :ok = SettingsState.put(site_id, Roles.key(), %{"value" => value})
          end
        end

        expected =
          for member <- members,
              member.role in ProjectRole.answering(level, member.site_id),
              into: MapSet.new(),
              do: member.id

        assert answering_members(level, ids) == expected
      end
    end
  end
end
