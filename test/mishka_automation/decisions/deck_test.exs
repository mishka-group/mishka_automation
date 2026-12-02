# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.DeckTest do
  # One test runs the engine, whose Jido processes share the sandbox.
  use MishkaAutomation.DataCase, async: false

  @workflow "admin:dashboard:automation:workflow"
  @decision "admin:dashboard:automation:decision"

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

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
      "trigger" => %{"type" => "manual"},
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
      |> MishkaAutomation.create_workflow!(actor: admin, tenant: site.id)
      |> MishkaAutomation.publish_workflow!(actor: admin, tenant: site.id)

    run =
      MishkaAutomation.start_run!(%{workflow_id: workflow.id},
        actor: people.runner,
        tenant: site.id
      )

    %{site: site, admin: admin, people: people, run: run}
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
    MishkaAutomation.Test.Engine.drain()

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

  test "each tab reads only its own cards, in one query", ctx do
    ended = ended!(ctx)
    open = card!(ctx, ["role:publisher"])
    editor = ctx.people.publisher

    handler = "deck-queries-#{inspect(self())}"

    :telemetry.attach(
      handler,
      [:mishka_automation, :repo, :query],
      &MishkaAutomation.Test.PluginCase.queried/4,
      self()
    )

    assert ids(ctx, editor) == MapSet.new([open.id])
    :telemetry.detach(handler)
    queries = for :queried <- flush(), do: 1

    assert ids(ctx, editor, :deck_expired) == MapSet.new([ended.id])
    assert ids(ctx, editor, :deck_answered) == MapSet.new()
    assert length(queries) == 1
  end

  defp flush do
    receive do
      message -> [message | flush()]
    after
      0 -> []
    end
  end
end
