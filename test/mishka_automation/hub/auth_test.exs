# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AuthTest do
  @moduledoc """
  The hub's sign-in (#172): a live key of the request's site and group is its user there, and
  every other key gets the same refusal: none, malformed, unknown, revoked, ended, rotated away, of
  another site, of another group, of a person who lost staff or is gone, of a site user while the
  site keeps its users out (#176). A site without Automation
  has no hub, a tight loop of bad keys waits, and the key is never logged.
  """
  # Marking Automation installed refreshes the settings cache from its own process.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.Hub.{Auth, Caller}
  alias MishkaAutomation.HubClient
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings

  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @run "admin:dashboard:automation:run"

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    user =
      create_user_with_permissions!([@keys, "admin:dashboard:automation:run"], site_id: site.id)

    client = issue!(user, site, "read")
    %{site: site, user: user, client: client, token: client.__metadata__.token}
  end

  defp issue!(user, site, group) do
    HubClient
    |> Ash.Changeset.for_create(
      :issue,
      %{name: "agent-#{System.unique_integer([:positive])}", group: group},
      actor: user,
      tenant: site.id
    )
    |> Ash.create!()
  end

  defp conn(site, token, ip \\ {10, 0, 0, 1}) do
    conn = %{Plug.Test.conn(:post, "/mcp/read") | remote_ip: ip}
    conn = Plug.Conn.assign(conn, :current_site, site)

    case token do
      nil -> conn
      token -> Plug.Conn.put_req_header(conn, "authorization", "Bearer " <> token)
    end
  end

  test "a live key is its person on its site and group, read only", ctx do
    ref = watch_telemetry([Auth.event()])

    assert {:ok, %Caller{} = caller} = Auth.caller(conn(ctx.site, ctx.token), "read")
    assert caller.user.id == ctx.user.id and caller.site_id == ctx.site.id
    assert caller.group == "read" and caller.read_only and caller.client_id == ctx.client.id
    assert caller.client_name == ctx.client.name

    client_id = ctx.client.id
    assert_receive {_event, ^ref, %{count: 1}, %{outcome: :ok, client_id: ^client_id}}
  end

  test "a good key costs four reads, each by a key, and notes its use at most once a minute",
       ctx do
    {_answer, first} = queries(fn -> Auth.caller(conn(ctx.site, ctx.token), "read") end)
    {_answer, again} = queries(fn -> Auth.caller(conn(ctx.site, ctx.token), "read") end)

    assert Enum.count(first, &(&1 == "mishka_automation_hub_clients")) == 2

    assert again == [
             "mishka_automation_hub_keys",
             "mishka_automation_hub_clients",
             "users",
             "users"
           ]

    assert %{last_used_at: %DateTime{}} =
             Ash.get!(HubClient, ctx.client.id, authorize?: false, tenant: ctx.site.id)
  end

  describe "caller_of/1" do
    test "a client read in its site's tenant finds its master person, as the door does", ctx do
      master =
        MishkaCmsCore.Test.Admin.create_admin(
          "hub-auth-#{System.unique_integer([:positive])}@example.com"
        )

      key =
        HubClient
        |> Ash.Changeset.for_create(
          :master_issue,
          %{name: "master-key", group: "all", site_id: ctx.site.id, read_only: false},
          actor: master
        )
        |> Ash.create!()

      read = Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false)

      assert {:ok, %Caller{} = caller} = Auth.caller_of(read)
      assert caller.user.id == master.id and caller.group == "all" and not caller.read_only

      assert {:ok, door} = Auth.caller(conn(ctx.site, key.__metadata__.token), "all")
      assert door.user.id == caller.user.id and door.client_id == caller.client_id
    end

    test "a client the door refuses is :unauthorized", ctx do
      ctx.client
      |> Ash.Changeset.for_update(:revoke, %{why: "lost"}, actor: ctx.user, tenant: ctx.site.id)
      |> Ash.update!()

      revoked = Ash.get!(HubClient, ctx.client.id, tenant: ctx.site.id, authorize?: false)
      assert {:error, :unauthorized} = Auth.caller_of(revoked)
    end
  end

  test "a key with one letter changed fails its checksum and reads nothing", ctx do
    "mhub_" <> rest = ctx.token
    <<first, tail::binary>> = rest
    changed = "mhub_" <> <<if(first == ?A, do: ?B, else: ?A)>> <> tail

    {answer, read} = queries(fn -> Auth.caller(conn(ctx.site, changed), "read") end)

    assert {:error, :unauthorized} = answer
    assert read == []
  end

  test "a well-formed key that names no row is one read of the key rows", ctx do
    # encode62 refuses a leading zero byte, so a real key never starts with one
    token = <<1>> <> :crypto.strong_rand_bytes(31) <> Ecto.UUID.bingenerate()

    unknown =
      "mhub_" <>
        AshAuthentication.Base.encode62(token) <>
        "_" <> AshAuthentication.Base.encode62(:erlang.crc32(token))

    {answer, read} = queries(fn -> Auth.caller(conn(ctx.site, unknown), "read") end)

    assert {:error, :unauthorized} = answer
    assert read == ["mishka_automation_hub_keys"]
  end

  test "no key, a malformed key and an unknown key get the same refusal", ctx do
    malformed = String.slice(ctx.token, 0, 20)
    unknown = "mhub_" <> String.duplicate("A", 43)

    for token <- [nil, malformed, unknown, "Basic abc"] do
      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, token), "read")
    end
  end

  test "a revoked, an ended and a rotated-away key are refused", ctx do
    revoked = issue!(ctx.user, ctx.site, "read")
    ended = issue!(ctx.user, ctx.site, "read")
    rotated = issue!(ctx.user, ctx.site, "read")

    revoked
    |> Ash.Changeset.for_update(:revoke, %{why: "lost"}, actor: ctx.user, tenant: ctx.site.id)
    |> Ash.update!()

    Ash.Seed.update!(ended, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :second)})

    new =
      rotated
      |> Ash.Changeset.for_update(:rotate, %{}, actor: ctx.user, tenant: ctx.site.id)
      |> Ash.update!()

    for client <- [revoked, ended, rotated] do
      assert {:error, :unauthorized} =
               Auth.caller(conn(ctx.site, client.__metadata__.token), "read")
    end

    assert {:ok, _caller} = Auth.caller(conn(ctx.site, new.__metadata__.token), "read")
  end

  test "a known key refused at the door is logged once a minute with why; an unknown one is not",
       ctx do
    revoked = issue!(ctx.user, ctx.site, "read")
    ended = issue!(ctx.user, ctx.site, "read")

    revoked
    |> Ash.Changeset.for_update(:revoke, %{why: "lost"}, actor: ctx.user, tenant: ctx.site.id)
    |> Ash.update!()

    Ash.Seed.update!(ended, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :second)})
    unknown = "mhub_" <> String.duplicate("B", 43)

    for token <- [revoked.__metadata__.token, ended.__metadata__.token, unknown],
        _twice <- 1..2 do
      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, token), "read")
    end

    rows = Ash.read!(MishkaAutomation.HubCall, tenant: ctx.site.id, authorize?: false)

    assert rows |> Enum.map(&{&1.client_id, &1.outcome, &1.reason}) |> Enum.sort() ==
             Enum.sort([{revoked.id, :refused, "revoked"}, {ended.id, :refused, "ended"}])

    assert Enum.all?(rows, &(&1.group == "read" and &1.user_id == ctx.user.id))

    assert MishkaAutomationWeb.Hub.Cells.refused_text("revoked") == "refused: key revoked"
    assert MishkaAutomationWeb.Hub.Cells.refused_text("ended") == "refused: key ended"
  end

  test "a key works only on its own site and its own group", ctx do
    other = create_site!()
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    assert {:error, :unauthorized} = Auth.caller(conn(other, ctx.token), "read")
    assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.token), "all")
    assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.token), "no_such_group")
  end

  test "a person who lost staff is refused a staff group, and their own unless the site opens it",
       ctx do
    account = issue!(ctx.user, ctx.site, "account")

    ctx.user
    |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: []},
      authorize?: false,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.token), "read")

    assert {:error, :unauthorized} =
             Auth.caller(conn(ctx.site, account.__metadata__.token), "account")

    :ok = MishkaAutomation.Test.Hub.open_to_site_users!(ctx.site.id, ["account"])
    assert {:ok, _caller} = Auth.caller(conn(ctx.site, account.__metadata__.token), "account")

    :ok = MishkaAutomation.Test.Hub.open_to_site_users!(ctx.site.id, [])

    assert {:error, :unauthorized} =
             Auth.caller(conn(ctx.site, account.__metadata__.token), "account")
  end

  test "a person who is gone takes their keys with them", ctx do
    Ash.destroy!(ctx.user, action: :destroy, authorize?: false, tenant: ctx.site.id)

    assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.token), "read")
  end

  test "a person moved to another site after the key was made is refused", ctx do
    other = create_site!()
    Ash.Seed.update!(ctx.user, %{site_id: other.id})

    assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.token), "read")
  end

  test "a site without Automation, or with it switched off, has no hub", ctx do
    bare = create_site!()
    assert {:error, :closed} = Auth.caller(conn(bare, ctx.token), "read")
    assert {:error, :closed} = Auth.caller(conn(nil, ctx.token), "read")

    Settings.put("mishka_automation.active", false, site_id: ctx.site.id)
    assert {:error, :closed} = Auth.caller(conn(ctx.site, ctx.token), "read")
  end

  test "an address that failed #{Auth.failures()} times in a minute waits; a good key there is still let in",
       ctx do
    # Many agents share one address behind an office or CI network: one of them with a bad key
    # must not lock the others out.
    ip = {10, 9, 8, 7}
    bad = "mhub_" <> String.duplicate("B", 43)

    for _try <- 1..Auth.failures() do
      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, bad, ip), "read")
    end

    assert {:error, {:slow_down, ms}} = Auth.caller(conn(ctx.site, bad, ip), "read")
    assert ms in 1..60_000
    assert {:error, {:slow_down, _ms}} = Auth.caller(conn(ctx.site, nil, ip), "read")
    assert {:ok, _caller} = Auth.caller(conn(ctx.site, ctx.token, ip), "read")
    assert {:ok, _caller} = Auth.caller(conn(ctx.site, ctx.token, {10, 9, 8, 6}), "read")
  end

  describe "a key that acts as another person" do
    setup ctx do
      manager = create_user_with_permissions!([@manage, @run], site_id: ctx.site.id)
      runner = create_user_with_permissions!([@run], site_id: ctx.site.id)

      theirs =
        HubClient
        |> Ash.Changeset.for_create(
          :issue,
          %{name: "for-runner", group: "read", user_id: runner.id},
          actor: manager,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      %{manager: manager, runner: runner, theirs: theirs, theirs_token: theirs.__metadata__.token}
    end

    test "is its person while the maker holds the manage area and all the person holds", ctx do
      assert {:ok, caller} = Auth.caller(conn(ctx.site, ctx.theirs_token), "read")
      assert caller.user.id == ctx.runner.id
    end

    test "is refused once its maker loses the manage area", ctx do
      holds!(ctx.manager, [@run])

      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.theirs_token), "read")
    end

    test "is refused once its person holds what its maker does not", ctx do
      holds!(ctx.runner, [@run, "admin:dashboard:*"])

      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.theirs_token), "read")
    end

    test "a person's own key another one rotated is that one's to answer for",
         ctx do
      manager = create_user_with_permissions!([@keys, @manage], site_id: ctx.site.id)

      own =
        HubClient
        |> Ash.Changeset.for_create(:issue, %{name: "own", group: "read"},
          actor: create_user_with_permissions!([@keys], site_id: ctx.site.id),
          tenant: ctx.site.id
        )
        |> Ash.create!()

      rotated = rotated!(own, manager)
      token = rotated.__metadata__.token
      assert {:ok, %{user: %{id: id}}} = Auth.caller(conn(ctx.site, token), "read")
      assert id == own.user_id

      holds!(manager, [@keys])
      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, token), "read")
    end

    test "stays its maker's to answer for when its person rotates it", ctx do
      token = rotated!(ctx.theirs, ctx.runner).__metadata__.token
      assert {:ok, _caller} = Auth.caller(conn(ctx.site, token), "read")

      holds!(ctx.manager, [@run])
      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, token), "read")
    end

    test "is refused once its maker is gone, and a rotate by a maker who lost manage gives nothing that works",
         ctx do
      holds!(ctx.manager, [@run])

      rotated =
        ctx.theirs
        |> Ash.Changeset.for_update(:rotate, %{}, actor: ctx.manager, tenant: ctx.site.id)
        |> Ash.update()

      case rotated do
        {:ok, client} ->
          assert {:error, :unauthorized} =
                   Auth.caller(conn(ctx.site, client.__metadata__.token), "read")

        {:error, %Ash.Error.Forbidden{}} ->
          :ok
      end

      holds!(ctx.manager, [@manage, @run])
      Ash.destroy!(ctx.manager, action: :destroy, authorize?: false, tenant: ctx.site.id)

      assert {:error, :unauthorized} = Auth.caller(conn(ctx.site, ctx.theirs_token), "read")
    end
  end

  defp rotated!(client, actor) do
    client
    |> Ash.Changeset.for_update(:rotate, %{}, actor: actor, tenant: client.site_id)
    |> Ash.update!()
  end

  defp holds!(user, names) do
    user
    |> Ash.Changeset.for_update(
      :assign_permissions,
      %{permission_ids: Enum.map(names, &named_permission!(&1).id)},
      authorize?: false,
      tenant: user.site_id
    )
    |> Ash.update!()
  end

  test "the key is never written to the log or to a telemetry event", ctx do
    ref = watch_telemetry([Auth.event()])

    log =
      capture_log(fn ->
        Auth.caller(conn(ctx.site, ctx.token), "read")
        Auth.caller(conn(ctx.site, ctx.token), "all")
      end)

    refute log =~ ctx.token

    for _answer <- 1..2 do
      assert_receive {_event, ^ref, _measurements, metadata}
      refute inspect(metadata) =~ ctx.token
    end
  end
end
