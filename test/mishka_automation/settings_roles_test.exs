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

  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.Settings.Roles
  alias MishkaAutomation.Wait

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

    waits? = fn ->
      person = Enum.find(Roster.everyone(ctx.site.id), &(&1.id == runner.id))

      ctx.site.id
      |> Roster.waiting()
      |> Enum.find(&(&1.id == card.id))
      |> Roster.waits_for?(person, Roster.members(ctx.site.id))
    end

    assert MapSet.member?(deck.(), card.id)
    assert waits?.()

    assert {:ok, _abilities} = Roles.save(ctx.admin, ctx.site.id, "runner", ~w(see run))
    refute MapSet.member?(deck.(), card.id)
    refute waits?.()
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
end
