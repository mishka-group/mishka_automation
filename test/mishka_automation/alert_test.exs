# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AlertTest do
  @moduledoc """
  An alert on the Control room's log (`MishkaAutomation.Alert`): its `:check` trigger tells its
  people in the bell once a window when the log goes over its line, never under it, never while
  muted or snoozed, and the windows kept in quiet hours go out as one message in the morning; it
  tells only people of its own site; and a check with nothing to do broadcasts nothing.
  """

  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Alert
  alias MishkaAutomation.Alert.Watch
  alias MishkaAutomation.Resources.Changes.CheckAlert
  alias MishkaAutomation.RunEvent
  alias MishkaCmsCore.Notify.Notification

  setup :automation_site

  setup ctx do
    draft = %{
      "meta" => %{"name" => "Digest"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "wait", "name" => "wait"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "wait",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 5}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    %{run: start_run!(%{workflow_id: workflow.id}, opts(ctx))}
  end

  defp alert!(ctx, attrs \\ %{}) do
    %{name: "Step errors", source: "step", level: "error", more_than: 2, within: 5}
    |> Map.merge(%{people: [ctx.admin.id], quiet: false})
    |> Map.merge(attrs)
    |> MishkaAutomation.create_alert!(opts(ctx))
  end

  defp lines!(ctx, count, kind \\ "step_failed", message \\ "The shop answered 401") do
    for _line <- 1..count//1 do
      Ash.Seed.seed!(RunEvent, %{
        site_id: ctx.site.id,
        run_id: ctx.run.id,
        kind: kind,
        message: message
      })
    end
  end

  defp check! do
    AshOban.Test.schedule_and_run_triggers({Alert, :check}, with_recursion: true)
  end

  defp told(ctx) do
    Notification
    |> Ash.Query.filter(user_id == ^ctx.admin.id and type == "automation:control:alert")
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "over its line it tells its people once a window, with a link to the log kept to its rule",
       ctx do
    ref = watch_telemetry([CheckAlert.told_event()])
    alert = alert!(ctx, %{contains: "401"})
    lines!(ctx, 3)
    lines!(ctx, 5, "step_failed", "Something else")
    [topic] = MishkaAutomation.Topics.alerts(ctx.site.id)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    check!()

    assert_received %Phoenix.Socket.Broadcast{topic: ^topic, event: "check"}

    assert_receive {[:mishka_cms, :automation_alert, :told], ^ref, %{lines: 3}, meta}
    assert meta.alert_id == alert.id
    refute meta.held?

    assert [notice] = told(ctx)
    assert notice.title == "Alert: Step errors"
    assert notice.icon == "hero-bell"
    assert notice.body =~ "3 events in the last 5 min, more than its line of 2."
    assert notice.link =~ "source=step"
    assert notice.link =~ "q=401"

    lines!(ctx, 4)
    check!()
    assert length(told(ctx)) == 1
    refute_received {[:mishka_cms, :automation_alert, :told], ^ref, _measures, _meta}
  end

  test "under its line, muted or snoozed it tells nobody", ctx do
    under = alert!(ctx, %{name: "Under", more_than: 5})

    muted =
      ctx
      |> alert!(%{name: "Muted"})
      |> Ash.Changeset.for_update(:set, %{muted: true}, opts(ctx))
      |> Ash.update!()

    lines!(ctx, 3)

    snoozed =
      ctx
      |> alert!(%{name: "Snoozed"})
      |> Ash.Changeset.for_update(
        :set,
        %{snoozed_until: DateTime.add(DateTime.utc_now(), 1, :hour)},
        opts(ctx)
      )
      |> Ash.update!()

    check!()

    assert told(ctx) == []

    for alert <- [under, muted, snoozed] do
      assert is_nil(Ash.get!(Alert, alert.id, opts(ctx)).told_at)
    end
  end

  test "the windows kept in quiet hours go out as one message after them", ctx do
    alert = alert!(ctx)
    Ash.Seed.update!(alert, %{held: 2, held_at: DateTime.add(DateTime.utc_now(), -8, :hour)})

    check!()

    assert [notice] = told(ctx)
    assert notice.body =~ "It went over its line 2 times in the quiet hours"
    assert %{held: 0, held_at: nil} = Ash.get!(Alert, alert.id, opts(ctx))
  end

  test "a check with nothing to do writes and broadcasts nothing", ctx do
    alert = alert!(ctx)
    [topic] = MishkaAutomation.Topics.alerts(ctx.site.id)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    check!()

    refute_received %Phoenix.Socket.Broadcast{topic: ^topic}
    assert Ash.get!(Alert, alert.id, opts(ctx)).updated_at == alert.updated_at
  end

  test "it tells only people of its own site or masters", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert {:error, %Ash.Error.Invalid{} = error} =
             MishkaAutomation.create_alert(
               %{name: "Leak", people: [ctx.admin.id, stranger.id]},
               opts(ctx)
             )

    assert Exception.message(error) =~ "Pick people of this site."
  end

  describe "what a check decides" do
    setup do
      %{
        alert: %{more_than: 2, within: 5, quiet: true, told_at: nil, held: 0, held_at: nil},
        noon: ~U[2026-12-08 12:00:00Z],
        night: ~U[2026-12-08 23:30:00Z]
      }
    end

    test "tells over its line, and again only once its window has passed", ctx do
      assert Watch.decide(ctx.alert, 3, ctx.noon, "Etc/UTC") == :tell
      assert Watch.decide(ctx.alert, 2, ctx.noon, "Etc/UTC") == :none

      told = %{ctx.alert | told_at: DateTime.add(ctx.noon, -4, :minute)}
      assert Watch.decide(told, 9, ctx.noon, "Etc/UTC") == :none

      told = %{ctx.alert | told_at: DateTime.add(ctx.noon, -5, :minute)}
      assert Watch.decide(told, 9, ctx.noon, "Etc/UTC") == :tell
    end

    test "keeps a window in quiet hours, in the site's zone, and sends them after", ctx do
      assert Watch.decide(ctx.alert, 3, ctx.night, "Etc/UTC") == :hold
      assert Watch.decide(ctx.alert, 3, ~U[2026-12-08 13:30:00Z], "Asia/Tokyo") == :hold
      assert Watch.decide(%{ctx.alert | quiet: false}, 3, ctx.night, "Etc/UTC") == :tell

      kept = %{ctx.alert | held: 1, held_at: DateTime.add(ctx.night, -1, :minute)}
      assert Watch.decide(kept, 3, ctx.night, "Etc/UTC") == :none
      assert Watch.decide(kept, 0, ctx.noon, "Etc/UTC") == :morning
    end
  end
end
