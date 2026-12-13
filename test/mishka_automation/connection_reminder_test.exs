# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionReminderTest do
  @moduledoc """
  "Remind me" on a connection whose secret ends soon (#72): the reminder is kept for the person who
  asks, in 3 days or the day before the end; the `:remind` trigger tells them in the bell once its
  time has come and not before; taken back, nothing is sent; a secret replaced meanwhile needs no
  note. Only the settings area of the connection's site, or a master, sets one. "Warn me N days
  before it ends" keeps the same reminder by itself.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Connection
  alias MishkaAutomation.Resources.Changes.ConnectionRemind
  alias MishkaCmsCore.Notify.Notification

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: site.id)

    opts = [actor: admin, tenant: site.id]

    connection =
      %{name: "Warehouse API", kind: "webhook_secret", secret: "a-long-secret-1", ends_in: "30"}
      |> MishkaAutomation.create_connection!(opts)
      |> Ash.Seed.update!(%{ends_at: DateTime.add(DateTime.utc_now(), 5, :day)})

    %{site: site, admin: admin, opts: opts, connection: connection}
  end

  defp remind_me(connection, opts),
    do: Ash.update(connection, %{}, Keyword.put(opts, :action, :remind_me))

  defp run_reminders,
    do: AshOban.Test.schedule_and_run_triggers({Connection, :remind}, with_recursion: true)

  defp notes(user, site_id) do
    Notification
    |> Ash.Query.filter(user_id == ^user.id and type == "automation:connection:ends_soon")
    |> Ash.read!(authorize?: false, tenant: site_id)
  end

  defp come!(connection),
    do: Ash.Seed.update!(connection, %{remind_at: DateTime.add(DateTime.utc_now(), -1, :minute)})

  test "it comes in 3 days, or the day before the end when that is sooner" do
    now = ~U[2026-12-08 12:00:00Z]

    assert ConnectionRemind.remind_at(now, ~U[2026-12-13 12:00:00Z]) == ~U[2026-12-11 12:00:00Z]
    assert ConnectionRemind.remind_at(now, ~U[2026-12-10 12:00:00Z]) == ~U[2026-12-09 12:00:00Z]
    assert ConnectionRemind.remind_at(now, ~U[2026-12-08 22:00:00Z]) == ~U[2026-12-08 17:00:00Z]
  end

  test "the note is sent once its time has come, not before, and the reminder is cleared", ctx do
    ref = watch_telemetry([ConnectionRemind.reminded_event()])
    {:ok, set} = remind_me(ctx.connection, ctx.opts)

    assert set.remind_to_id == ctx.admin.id
    assert DateTime.diff(set.remind_at, DateTime.utc_now(), :hour) in 71..72

    run_reminders()
    assert notes(ctx.admin, ctx.site.id) == []

    come!(set)
    run_reminders()

    assert [%{title: "A connection ends soon", body: body, link: link}] =
             notes(ctx.admin, ctx.site.id)

    assert unmarked(body) =~ ~s("Warehouse API" ends on)
    assert link == MishkaAutomationWeb.Routes.connection_path(set, site: true)
    assert_received {_event, ^ref, %{count: 1}, %{connection_id: id}} when id == set.id

    cleared = MishkaAutomation.get_connection!(set.id, ctx.opts)
    assert {cleared.remind_at, cleared.remind_to_id} == {nil, nil}

    run_reminders()
    assert length(notes(ctx.admin, ctx.site.id)) == 1
  end

  test "a reminder taken back sends nothing", ctx do
    {:ok, set} = remind_me(ctx.connection, ctx.opts)
    {:ok, forgot} = Ash.update(set, %{}, Keyword.put(ctx.opts, :action, :forget_reminder))

    assert forgot.remind_at == nil
    run_reminders()
    assert notes(ctx.admin, ctx.site.id) == []
  end

  test "a secret replaced meanwhile with a later end needs no note", ctx do
    {:ok, set} = remind_me(ctx.connection, ctx.opts)

    set
    |> come!()
    |> Ash.Seed.update!(%{ends_at: DateTime.add(DateTime.utc_now(), 90, :day)})

    run_reminders()
    assert notes(ctx.admin, ctx.site.id) == []
    assert MishkaAutomation.get_connection!(set.id, ctx.opts).remind_at == nil
  end

  test "a secret with no end, or one that ended, has nothing to remind of", ctx do
    endless = Ash.Seed.update!(ctx.connection, %{ends_at: nil})
    assert {:error, error} = remind_me(endless, ctx.opts)
    assert Exception.message(error) =~ "no end date"

    ended =
      Ash.Seed.update!(ctx.connection, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :day)})

    assert {:error, error} = remind_me(ended, ctx.opts)
    assert Exception.message(error) =~ "ended already"
  end

  test "only the settings area of its own site sets one; a master sets one on any site", ctx do
    builder =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             remind_me(ctx.connection, actor: builder, tenant: ctx.site.id)

    other = create_site!(name: "shop")

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: other.id)

    assert {:error, _refused} = remind_me(ctx.connection, actor: stranger, tenant: other.id)

    master = create_user_with_permissions!(["admin:dashboard:*"])

    {:ok, set} =
      ctx.connection
      |> Ash.Resource.put_metadata(:tenant, nil)
      |> Ash.update(%{}, action: :master_remind_me, actor: master)

    assert set.remind_to_id == master.id

    come!(set)
    run_reminders()
    assert [%{site_id: site_id}] = notes(master, ctx.site.id)
    assert site_id == ctx.site.id
  end

  test "a connection that ends in 14 days warns the person who set Warn me 14 days before", ctx do
    ending =
      Ash.Seed.update!(ctx.connection, %{ends_at: DateTime.add(DateTime.utc_now(), 14, :day)})

    warned = MishkaAutomation.update_connection!(ending, %{warn_days: 14}, ctx.opts)
    assert warned.remind_to_id == ctx.admin.id
    assert DateTime.diff(warned.remind_at, DateTime.utc_now(), :minute) in -1..1

    run_reminders()

    assert [%{body: body}] = notes(ctx.admin, ctx.site.id)
    assert unmarked(body) =~ ~s("Warehouse API" ends on)

    later = MishkaAutomation.update_connection!(warned, %{warn_days: 3}, ctx.opts)
    assert DateTime.diff(later.remind_at, later.ends_at, :day) == -3
  end
end
