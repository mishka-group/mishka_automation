# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionHistoryTest do
  @moduledoc """
  A connection's history (#72, "What changed"; #15): saving it, replacing its secret, testing,
  pausing, resuming and removing it each keep one row with who and when, and the reason given;
  the history outlives a removed connection, never holds the secret, is written by no person, and
  a site reads only its own rows while a master reads any site's. Saved with `check`, a
  connection is tested first and a failed check saves nothing (#34). "Test it after saving" tests
  once on each save and keeps the result, whatever it says.
  """
  # Req.Test's stub is shared with the processes the test's actions start.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Connection, ConnectionChange}

  @base "https://93.184.215.14"
  @secret "wh-9f3c-first-secret"
  @new_secret "wh-77aa-second-secret"

  setup :set_req_test_to_shared

  setup do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    connection =
      MishkaAutomation.create_connection!(
        %{name: "Warehouse API", kind: "api_key", base_url: @base, secret: @secret},
        opts
      )

    %{site: site, admin: admin, opts: opts, connection: connection}
  end

  defp history(connection, opts) do
    ConnectionChange
    |> Ash.Query.for_read(:of_connection, %{connection_id: connection.id}, opts)
    |> Ash.read!()
  end

  test "each change keeps one row with who, when and why, newest first", ctx do
    connection = ctx.connection

    replaced =
      MishkaAutomation.update_connection!(
        connection,
        %{secret: @new_secret, reason: "Rotated after the audit"},
        ctx.opts
      )

    tested = MishkaAutomation.test_connection!(replaced, ctx.opts)

    paused =
      MishkaAutomation.update_connection!(
        tested,
        %{paused: true, reason: "The warehouse moves"},
        ctx.opts
      )

    resumed = MishkaAutomation.update_connection!(paused, %{paused: false}, ctx.opts)
    :ok = MishkaAutomation.destroy_connection(resumed, ctx.opts)

    rows = history(connection, ctx.opts)

    assert Enum.map(rows, & &1.kind) ==
             [:removed, :resumed, :paused, :tested, :secret_replaced, :added]

    assert Enum.all?(rows, &(&1.by_id == ctx.admin.id and is_struct(&1.inserted_at, DateTime)))
    assert Enum.all?(rows, &(&1.name == "Warehouse API"))

    by_kind = Map.new(rows, &{&1.kind, &1})
    assert by_kind.secret_replaced.reason == "Rotated after the audit"
    assert by_kind.paused.reason == "The warehouse moves"
    assert by_kind.tested.outcome == :answered
  end

  test "removing it keeps a row with why, and the history stays", ctx do
    :ok =
      ctx.connection
      |> Ash.Changeset.for_destroy(:destroy, %{reason: "Replaced by the new API"}, ctx.opts)
      |> Ash.destroy()

    assert [removed, added] = history(ctx.connection, ctx.opts)
    assert {removed.kind, removed.reason} == {:removed, "Replaced by the new API"}
    assert removed.by_id == ctx.admin.id
    assert added.kind == :added
  end

  test "a refused test is kept as refused", ctx do
    stub_net(&Plug.Conn.send_resp(&1, 401, "token_expired"))
    MishkaAutomation.test_connection!(ctx.connection, ctx.opts)

    assert [%{kind: :tested, outcome: :refused} | _rest] = history(ctx.connection, ctx.opts)
  end

  test "no row holds the secret, sealed or not", ctx do
    replaced =
      MishkaAutomation.update_connection!(
        ctx.connection,
        %{secret: @new_secret, reason: "Rotated"},
        ctx.opts
      )

    MishkaAutomation.test_connection!(replaced, ctx.opts)

    kept = inspect(Ash.read!(ConnectionChange, authorize?: false, tenant: ctx.site.id))

    for secret <- [@secret, @new_secret, ctx.connection.sealed_secret, replaced.sealed_secret],
        do: refute(kept =~ secret)
  end

  test "a site reads only its own rows; a master reads any site's, with its site", ctx do
    shop = create_site!(name: "shop")
    keeper = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)

    assert [_added] = history(ctx.connection, ctx.opts)
    assert [] == history(ctx.connection, actor: keeper, tenant: shop.id)

    assert {:ok, []} =
             ConnectionChange
             |> Ash.Query.for_read(:of_connection, %{connection_id: ctx.connection.id},
               actor: keeper,
               tenant: ctx.site.id
             )
             |> Ash.read()

    master = create_user_with_permissions!(["admin:dashboard:*"])

    assert [%{site: %{name: name}}] =
             ConnectionChange
             |> Ash.Query.for_read(:master_of_connection, %{connection_id: ctx.connection.id},
               actor: master
             )
             |> Ash.Query.load(:site)
             |> Ash.read!()

    assert name == ctx.site.name

    assert {:error, _master_only} =
             ConnectionChange
             |> Ash.Query.for_read(:master_of_connection, %{connection_id: ctx.connection.id},
               actor: ctx.admin
             )
             |> Ash.read()
  end

  test "a master's change keeps the master as who", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    connection = Ash.get!(Connection, ctx.connection.id, action: :master_get, actor: master)

    Ash.update!(connection, %{paused: true, reason: "Checked by the owner"},
      action: :master_update,
      actor: master
    )

    assert [%{kind: :paused, by_id: by_id, reason: "Checked by the owner"} | _rest] =
             history(ctx.connection, ctx.opts)

    assert by_id == master.id
  end

  test "a row is never written by a person", ctx do
    assert {:error, %Ash.Error.Forbidden{}} =
             ConnectionChange
             |> Ash.Changeset.for_create(
               :record,
               %{connection_id: ctx.connection.id, name: "Warehouse API", kind: :paused},
               ctx.opts
             )
             |> Ash.create()
  end

  describe "replaced with check" do
    test "the new secret is sealed, then tested, and both are kept in the history", ctx do
      ref = watch_telemetry([MishkaAutomation.Resources.Changes.TestConnection.tested_event()])

      replaced =
        MishkaAutomation.update_connection!(
          ctx.connection,
          %{secret: @new_secret, reason: "Rotated", check: true},
          ctx.opts
        )

      refute replaced.sealed_secret == ctx.connection.sealed_secret
      assert %{outcome: :answered} = replaced.__metadata__.test
      assert_received {_event, ^ref, _measures, %{outcome: :answered}}

      assert [
               %{kind: :tested, outcome: :answered},
               %{kind: :secret_replaced, reason: "Rotated"},
               %{kind: :added}
             ] = history(ctx.connection, ctx.opts)

      assert [%{source: :test, outcome: :answered}] =
               MishkaAutomation.ConnectionCall
               |> Ash.Query.filter(connection_id == ^ctx.connection.id)
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    end

    test "a refused check keeps the new secret, marks it refused and says why", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 401, "token_expired"))

      assert {:ok, replaced} =
               MishkaAutomation.update_connection(
                 ctx.connection,
                 %{secret: @new_secret, reason: "Rotated", check: true},
                 Keyword.put(ctx.opts, :load, [:health])
               )

      refute replaced.sealed_secret == ctx.connection.sealed_secret
      assert replaced.health == :refused
      assert %{outcome: :refused, status: 401, message: message} = replaced.__metadata__.test
      assert message =~ "401"

      assert [%{kind: :tested, outcome: :refused}, %{kind: :secret_replaced} | _rest] =
               history(ctx.connection, ctx.opts)
    end

    test "without check, or with no new secret, nothing is tested", ctx do
      MishkaAutomation.update_connection!(
        ctx.connection,
        %{secret: @new_secret, reason: "Rotated"},
        ctx.opts
      )

      MishkaAutomation.update_connection!(
        ctx.connection,
        %{description: "Stock", check: true},
        ctx.opts
      )

      refute Enum.any?(history(ctx.connection, ctx.opts), &(&1.kind == :tested))
    end
  end

  describe "saved with check" do
    defp checked(ctx, name) do
      MishkaAutomation.create_connection(
        %{name: name, kind: "api_key", base_url: @base, secret: @secret, check: true},
        ctx.opts
      )
    end

    test "a passing check saves it and keeps the test", ctx do
      assert {:ok, %Connection{} = connection} = checked(ctx, "Mail API")

      assert [%{kind: :tested, outcome: :answered}, %{kind: :added}] =
               history(connection, ctx.opts)
    end

    test "a refused check saves nothing and says why", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 401, "token_expired"))
      ref = watch_telemetry([MishkaAutomation.Resources.Changes.TestConnection.tested_event()])

      assert {:error, %Ash.Error.Invalid{errors: [error | _rest]}} = checked(ctx, "Mail API")

      assert_received {_event, ^ref, _measures, %{connection_id: nil, outcome: :refused}}
      assert error.field == :secret
      assert error.message =~ "The check failed"
      assert error.message =~ "401"
      assert [_only_the_first] = MishkaAutomation.list_connections!(ctx.opts)
    end
  end

  test "Test it after saving tests once on each save and keeps what it found", ctx do
    ref = watch_telemetry([MishkaAutomation.Resources.Changes.TestConnection.tested_event()])

    created =
      MishkaAutomation.create_connection!(
        %{
          name: "Stock API",
          kind: "api_key",
          base_url: @base,
          secret: @secret,
          test_after_save: true
        },
        ctx.opts
      )

    assert %{outcome: :answered} = created.__metadata__.test
    assert_received {_event, ^ref, _measures, %{connection_id: id}} when id == created.id
    refute_received {_event, ^ref, _measures, _meta}

    stub_net(&Plug.Conn.send_resp(&1, 401, "token_expired"))
    saved = MishkaAutomation.update_connection!(created, %{description: "Stock"}, ctx.opts)

    assert %{outcome: :refused} = saved.__metadata__.test
    assert_received {_event, ^ref, _measures, %{outcome: :refused}}
    assert [%{kind: :tested, outcome: :refused} | _rest] = history(created, ctx.opts)

    MishkaAutomation.update_connection!(ctx.connection, %{description: "Untested"}, ctx.opts)
    refute_received {_event, ^ref, _measures, _meta}
  end
end
