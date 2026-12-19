# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.TilesTest do
  @moduledoc """
  The numbers at the top of People are computed once a change for every reader of a site
  (`MishkaAutomation.People.Tiles`): each test waits on the computation's telemetry and on the
  broadcast it sends, never on time.
  """
  # The process that shares the numbers reads through the shared sandbox.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Events
  alias MishkaAutomation.People.Tiles
  alias MishkaAutomation.{Scope, Topics, Wait}
  alias MishkaAutomation.Settings.Roles
  alias MishkaCmsCore.Runtime.States.SettingsState

  @decision "admin:dashboard:automation:decision"

  setup :automation_site

  setup %{site: site, project: project} do
    workflow =
      Ash.Seed.seed!(MishkaAutomation.Workflow, %{
        site_id: site.id,
        project_id: project.id,
        name: "Tiles #{System.unique_integer([:positive])}"
      })

    run =
      Ash.Seed.seed!(MishkaAutomation.Run, %{
        site_id: site.id,
        workflow_id: workflow.id,
        state: :waiting,
        number: System.unique_integer([:positive])
      })

    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    watch_telemetry([Tiles.event()])
    %{run: run}
  end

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

  defp member!(ctx, user, role, may_answer \\ true) do
    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: user.id, role: role, may_answer: may_answer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  # A reader of `site_id`: a process that shows its numbers as a page does, computes them when
  # it is asked and hands each broadcast to the test.
  defp shown(site_id) do
    test = self()

    pid =
      spawn_link(fn ->
        :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.people_tiles(site_id))
        :ok = Tiles.view(site_id)
        send(test, {:reading, self()})
        read(test)
      end)

    assert_receive {:reading, ^pid}
    pid
  end

  defp read(test) do
    receive do
      {:people_tiles_compute, site_id} ->
        send(test, {:asked, self(), site_id})
        Tiles.run(site_id)

      {:people_tiles, _site_id, _numbers} = numbers ->
        send(test, {:heard, self(), numbers})
    end

    read(test)
  end

  defp next(site_id) do
    event = Tiles.event()
    assert_receive {^event, _ref, %{}, %{site_id: ^site_id, queries: queries}}
    assert_receive {:heard, _reader, {:people_tiles, ^site_id, numbers}}
    {numbers, queries}
  end

  test "two readers of a site cost one computation a change, and both get its numbers", ctx do
    before = Tiles.compute(ctx.site.id)
    one = shown(ctx.site.id)
    two = shown(ctx.site.id)

    card!(ctx, ["role:editor"])
    {numbers, queries} = next(ctx.site.id)

    assert numbers.waiting == before.waiting + 1
    assert_receive {:heard, other, {:people_tiles, _site, ^numbers}} when other in [one, two]
    assert queries in 1..8
    assert_received {:asked, asked, _site}
    assert asked in [one, two]
    refute_received {:asked, _reader, _site}
    event = Tiles.event()
    refute_received {^event, _ref, _measurements, %{site_id: _site}}
  end

  # The broadcasts of `site_id` until one holds what `fun` asks: a change that writes several
  # rows may be counted in more than one computation.
  defp until(site_id, fun) do
    assert_receive {:heard, _reader, {:people_tiles, ^site_id, numbers}}

    case fun.(numbers) do
      true -> numbers
      false -> until(site_id, fun)
    end
  end

  test "each change of the site moves the numbers it counts", ctx do
    runner = create_user_with_permissions!([@decision], site_id: ctx.site.id)
    shown(ctx.site.id)
    first = Tiles.compute(ctx.site.id)

    card = card!(ctx, ["role:runner"])
    opened = until(ctx.site.id, &(&1.waiting == first.waiting + 1))

    member!(ctx, runner, :runner)

    joined =
      until(ctx.site.id, &(&1.roles.runner == opened.roles.runner + 1))

    assert joined.approvers == opened.approvers + 1
    assert joined.on == opened.on + 1

    create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    granted = until(ctx.site.id, &(&1.full == joined.full + 1))
    assert granted.access == joined.access + 1

    {:ok, _kept} = Roles.save(ctx.admin, ctx.site.id, "runner", ["see"])
    saved = until(ctx.site.id, &(&1.approvers == granted.approvers - 1))
    assert saved.on == granted.on - 1

    {:ok, _answered} =
      Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

    assert until(ctx.site.id, &(&1.waiting == first.waiting)).waiting == saved.waiting - 1
  end

  test "a master on All sites hears every site's change; another site hears none", ctx do
    other = automation_site(%{})
    shown(nil)
    shown(other.site.id)

    card!(ctx, ["role:editor"])
    {all, _queries} = next(nil)

    assert all.waiting == Tiles.compute(nil).waiting
    refute_received {:heard, _reader, {:people_tiles, _other_site, _numbers}}
    assert Tiles.compute(other.site.id).waiting == 0
  end

  test "a card's people are those it waits for, the named first", ctx do
    named = create_user_with_permissions!([@decision], site_id: ctx.site.id)
    card = card!(ctx, ["user:" <> named.id])
    numbers = Tiles.compute(ctx.site.id)

    shown_card = Enum.find(numbers.cards, &(&1.id == card.id))
    assert [%{id: first, owner?: false} | rest] = shown_card.who
    assert first == named.id
    assert Enum.all?(rest, & &1.owner?)
    assert ctx.admin.id in Enum.map(rest, & &1.id)
  end

  @tag :capture_log
  test "an extension adds its own number to the top; one with no label is dropped", ctx do
    :ok = plug_in(Events.people_tiles(), MishkaAutomation.Test.Hooks.PeopleTile)
    card!(ctx, ["role:editor"])

    assert [%{key: "probe.cards", label: "Probe cards", value: 1}] =
             Tiles.compute(ctx.site.id).extra
  end
end
