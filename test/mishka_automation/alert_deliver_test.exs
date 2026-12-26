# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AlertDeliverTest do
  @moduledoc """
  Where an alert goes (`MishkaAutomation.Alert.Deliver`): a decision card for its people with
  the alert's words, which an answer closes; the bell alone opens no card; a plugin on
  `"automation:alert:deliver"` gets the alert only for its own target, the form offers only the
  bell, a card and the targets plugins add, and a stored target that lost its plugin is skipped
  with one log line.
  """

  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  require Ash.Query

  alias MishkaAutomation.Alert
  alias MishkaAutomation.Alert.Deliver
  alias MishkaAutomation.RunEvent
  alias MishkaAutomation.Wait

  defmodule ChatTarget do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:alert:deliver", initial: %{priority: 50}

    @impl true
    def call(%{alert: nil, targets: targets} = state),
      do: {:reply, %{state | targets: [%{key: "test_chat", label: "Test chat"} | targets]}}

    def call(%{target: "test_chat", alert: alert, message: message} = state) do
      :telemetry.execute([:test, :alert_target], %{count: 1}, %{
        alert_id: alert.id,
        title: message.title
      })

      {:reply, %{state | delivered: true}}
    end

    def call(state), do: {:reply, state}
  end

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
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    for _line <- 1..3 do
      Ash.Seed.seed!(RunEvent, %{
        site_id: ctx.site.id,
        run_id: run.id,
        kind: "step_failed",
        message: "The shop answered 401"
      })
    end

    :ok
  end

  defp alert!(ctx, deliver) do
    MishkaAutomation.create_alert!(
      %{
        name: "Step errors",
        source: "step",
        level: "error",
        more_than: 2,
        within: 5,
        people: [ctx.admin.id],
        quiet: false,
        deliver: deliver
      },
      opts(ctx)
    )
  end

  defp check!, do: AshOban.Test.schedule_and_run_triggers({Alert, :check}, with_recursion: true)

  defp cards(ctx) do
    Wait
    |> Ash.Query.filter(purpose == :alert)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a decision card opens for the named people with the alert's words; answering closes it",
       ctx do
    ref = watch_telemetry([Deliver.delivered_event()])
    alert = alert!(ctx, ["bell", "card"])

    check!()

    assert_received {_event, ^ref, _, %{target: "bell", outcome: :delivered}}
    assert_received {_event, ^ref, _, %{target: "card", outcome: :delivered}}

    assert [card] = cards(ctx)
    assert {card.state, card.card_class, card.run_id} == {:open, "alert", nil}
    assert card.asked == ["user:" <> ctx.admin.id]
    assert card.title == "Alert: Step errors"
    assert card.decision["body"] =~ "3 events in the last 5 min"
    assert card.decision["alert_id"] == alert.id
    assert card.decision["link"] =~ "source=step"
    assert card.until

    other = create_user!(site_id: ctx.site.id, email: "other@site.test")

    assert {:error, _refused} =
             MishkaAutomation.answer_wait(card, %{"answer" => "approved"},
               actor: other,
               tenant: ctx.site.id
             )

    {:ok, closed} = MishkaAutomation.answer_wait(card, %{"answer" => "approved"}, opts(ctx))
    assert closed.state == :answered
    assert closed.then_text == "The alert's card is closed"
  end

  test "an alert's card that nobody answers ends, and wakes nothing", ctx do
    alert!(ctx, ["card"])
    check!()
    [card] = cards(ctx)

    Ash.Seed.update!(card, %{until: DateTime.add(DateTime.utc_now(), -60)})

    AshOban.Test.schedule_and_run_triggers({Wait, :expire}, with_recursion: true)
    assert [%{state: :expired}] = cards(ctx)
  end

  test "a card the database refuses to end is one line of its id and the kind of the error",
       ctx do
    alert!(ctx, ["card"])
    check!()
    [card] = cards(ctx)
    Ash.Seed.update!(card, %{until: DateTime.add(DateTime.utc_now(), -60)})

    Ecto.Adapters.SQL.query!(
      Application.fetch_env!(:mishka_cms_core, :repo),
      "ALTER TABLE mishka_automation_waits ADD CONSTRAINT kept_open CHECK (state <> 'expired') NOT VALID"
    )

    log = capture_log(fn -> AshOban.Test.schedule_and_run_triggers({Wait, :expire}) end)

    assert log =~ "Error occurred for MishkaAutomation.Wait"
    assert log =~ card.id
    assert log =~ "Error occurred on action: expire."
    assert log =~ "Ash.Error."
    refute log =~ "kept_open"
  end

  test "an alert set to the bell only opens no card", ctx do
    alert!(ctx, ["bell"])
    check!()
    assert cards(ctx) == []
  end

  @tag :capture_log
  test "a plugin gets the alert for its own target only; a stored target nobody delivers is skipped",
       ctx do
    :ok = plug_in(Deliver.event(), ChatTarget, %{extension: :test})
    ref = watch_telemetry([[:test, :alert_target], Deliver.delivered_event()])

    assert Enum.map(Deliver.targets(), & &1.key) == ["bell", "card", "test_chat"]

    assert Alert.deliver_options(%{}) == [
             {"In their bell", "bell"},
             {"A decision card", "card"},
             {"Test chat", "test_chat"}
           ]

    made = alert!(ctx, ["test_chat"])
    alert = Ash.Seed.update!(made, %{deliver: ["test_chat", "slack"]})

    log = capture_log(fn -> check!() end)

    assert_received {[:test, :alert_target], ^ref, _, %{alert_id: alert_id, title: title}}
    assert {alert_id, title} == {alert.id, "Alert: Step errors"}
    refute_received {[:test, :alert_target], ^ref, _, _meta}
    assert_received {_event, ^ref, _, %{target: "test_chat", outcome: :delivered}}
    assert_received {_event, ^ref, _, %{target: "slack", outcome: :skipped}}
    assert log =~ ~s(was not sent to "slack": no installed plugin delivers it.)
    assert cards(ctx) == []
    assert Deliver.needs_plugin(alert.deliver) == ["slack"]
  end

  test "with no plugin the form offers the bell and a card only, and the drawer names a lost one" do
    assert Alert.deliver_options(%{}) == [{"In their bell", "bell"}, {"A decision card", "card"}]

    assert unmarked(MishkaAutomationWeb.Control.Alerts.ways(%{deliver: ["bell", "slack"]})) ==
             "In their bell, slack (Needs a plugin)"
  end
end
